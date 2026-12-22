-- Native Summary pane contracts over semantic generated roles: info and
-- memo content lands in its named fixed/group windows with generated
-- wording only, skills values carry their nature inks, move rows keep
-- their four named rows with generated detail text, performance prints no
-- numeric debug text, ribbons page through dedicated count/name/detail
-- roles, member chrome draws only proved sprite roles at producer
-- anchors, portraits use the exact supplied selector, palette blends
-- reach the shader with unnormalized targets, and every draw restores
-- graphics state. Geometry and wording here are test-local and minimal;
-- ROM-derived expectations live in the graphics suite.

local Assert = require("tests.support.Assert")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local MoveIconFixture = require("tests.support.MoveIconFixture")
local FakeGraphics = require("tests.support.FakeGraphics")
local SummaryPresentationFixture = require("tests.support.SummaryPresentationFixture")
local SummaryRenderer = require("libs.hgss.src.ui.SummaryRenderer")

local T = {}

local PAD_X = SummaryRenderer.MEMO_PAD_X
local PAD_Y = SummaryRenderer.TEXT_PAD_Y
local LINE_STEP = SummaryRenderer.LINE_STEP

---@param foreground integer[] rgb
---@param shadow integer[] rgb
---@return table<string, table<string, integer>> the opaque triple over a transparent backing
local function triple(foreground, shadow)
  return {
    foreground = { r = foreground[1], g = foreground[2], b = foreground[3], a = 255 },
    shadow = { r = shadow[1], g = shadow[2], b = shadow[3], a = 255 },
    background = { r = 0, g = 0, b = 0, a = 0 },
  }
end

local INKS = {
  ordinary = triple({ 255, 255, 255 }, { 107, 107, 107 }),
  dark = triple({ 72, 72, 72 }, { 180, 180, 180 }),
  statRaised = triple({ 255, 120, 120 }, { 107, 107, 107 }),
  statLowered = triple({ 120, 160, 255 }, { 107, 107, 107 }),
  movePanel = triple({ 72, 72, 72 }, { 200, 200, 200 }),
  male = triple({ 80, 140, 255 }, { 107, 107, 107 }),
  female = triple({ 255, 140, 200 }, { 107, 107, 107 }),
}

---@param pane string
---@param x integer
---@param y integer
---@param width integer
---@param height integer
---@param ink string?
---@param align string?
---@return table<string, unknown> one semantic window role
local function role(pane, x, y, width, height, ink, align)
  local record = {
    pane = pane,
    rect = { x = x, y = y, width = width, height = height },
    palette = 13,
    ink = ink or "ordinary",
  }
  if align ~= nil then
    record.align = align
  end
  return record
end

---@param seed integer distinct vertical slot so roles never overlap
---@return table<string, unknown> the semantic fixed roles this coverage names
local function fixedWindows(seed)
  local y = 165 + seed
  local windows = {}
  for index, name in ipairs({
    "infoTab",
    "trainerMemoTitle",
    "skillsTitle",
    "movesTab",
    "performanceTitle",
    "itemLabel",
    "dexNoLabel",
    "nameLabel",
    "typeLabel",
    "otLabel",
    "idNoLabel",
    "expPointsLabel",
    "toNextLabel",
    "hpLabel",
    "attackLabel",
    "defenseLabel",
    "spAttackLabel",
    "spDefenseLabel",
    "speedLabel",
    "abilityLabel",
    "exitLabel",
    "categoryLabel",
    "level",
    "powerLabel",
    "accuracyLabel",
    "ribbonsCountLabel",
    "ribbonsTab",
    "itemName",
    "nickname",
  }) do
    local pane = (name == "infoTab" or name == "movesTab" or name == "exitLabel" or name == "ribbonsTab") and "sub"
      or "main"
    windows[name] = role(pane, 2 + index * 4, y, 61, 16)
  end
  return windows
end

---@return table<string, unknown> per-group semantic pane roles with the produced census
local function groupWindows()
  return {
    info = {
      main = {
        memoBody = role("main", 8, 40, 240, 64),
        memoAuxLine = role("main", 8, 112, 240, 16),
      },
      sub = {
        dexNumber = role("sub", 8, 8, 72, 16),
        speciesName = role("sub", 72, 8, 100, 16, "ordinary", "center"),
        otName = role("sub", 176, 8, 72, 16),
        idNumber = role("sub", 176, 28, 72, 16, "ordinary", "right"),
        expPoints = role("sub", 8, 120, 120, 16),
        expToNext = role("sub", 132, 120, 116, 16, "ordinary", "right"),
      },
    },
    skills = {
      main = {
        hpValue = role("main", 8, 8, 80, 16),
        attackValue = role("main", 8, 28, 80, 16),
        defenseValue = role("main", 8, 48, 80, 16),
        spAttackValue = role("main", 96, 28, 80, 16),
        spDefenseValue = role("main", 96, 48, 80, 16),
        speedValue = role("main", 8, 68, 80, 16),
        abilityName = role("main", 8, 96, 120, 16),
        abilityDescription = role("main", 8, 116, 232, 32),
      },
      sub = {
        moveRow0 = role("sub", 8, 8, 120, 32),
        moveRow1 = role("sub", 8, 28, 120, 16),
        moveRow2 = role("sub", 8, 48, 120, 16),
        moveRow3 = role("sub", 8, 68, 120, 16),
        prospectiveRow = role("sub", 8, 88, 120, 16),
        detailPower = role("sub", 136, 8, 112, 16),
        detailAccuracy = role("sub", 136, 28, 112, 16),
        detailDescription = role("sub", 136, 48, 112, 48),
        moveFooter = role("sub", 8, 120, 240, 16),
        switchLabel = role("sub", 8, 136, 80, 16),
      },
    },
    performance = {
      main = {
        speed = role("main", 8, 8, 120, 16),
        power = role("main", 8, 32, 120, 16),
        skill = role("main", 8, 56, 120, 16),
        stamina = role("main", 8, 80, 120, 16),
        jump = role("main", 8, 104, 120, 16),
      },
      sub = {
        ribbonCount = role("sub", 8, 8, 240, 16),
        ribbonName = role("sub", 8, 120, 240, 16),
        ribbonDescription = role("sub", 8, 140, 240, 40),
      },
    },
  }
end

---@return table<string, string> generated labels with synthetic wording
local function generatedLabels()
  return {
    info = "SYN-INFO",
    trainerMemo = "SYN-MEMO",
    skills = "SYN-SKILLS",
    battleMoves = "SYN-MOVES",
    performance = "SYN-PERFORMANCE",
    ribbons = "SYN-RIBBONS-TAB",
    itemLabel = "SYN-ITEM",
    noItem = "SYN-NO-ITEM",
    genderMale = "SYN-MALE",
    genderFemale = "SYN-FEMALE",
    dexNoLabel = "SYN-DEX",
    typeLabel = "SYN-TYPE",
    idNoLabel = "SYN-ID",
    expPointsLabel = "SYN-EXP",
    toNextLabel = "SYN-NEXT",
    ribbonsCountLabel = "SYN-RIBBONS",
    hpLabel = "SYN-HP",
    attackLabel = "SYN-ATTACK",
    defenseLabel = "SYN-DEFENSE",
    spAttackLabel = "SYN-SP-ATK",
    spDefenseLabel = "SYN-SP-DEF",
    speedLabel = "SYN-SPEED",
    abilityLabel = "SYN-ABILITY",
    ppLabel = "SYN-PP",
    slashSeparator = "/",
    dashes = "SYN-DASHES",
    dashesLong = "SYN-LONG-DASHES",
    moveNone = "SYN-MOVE-NONE",
    unknownValue = "???",
    shinyLeaf = "SYN-SHINY-LEAF",
    powerLabel = "SYN-POWER",
    accuracyLabel = "SYN-ACCURACY",
    categoryLabel = "SYN-CATEGORY",
    switchLabel = "SYN-SWITCH",
    switchMoveButton = "SYN-SWITCH",
    cancelLabel = "SYN-CANCEL",
    forgetLabel = "SYN-FORGET",
    hmWarning = "SYN-HM-WARNING",
    forgetButton = "SYN-FORGET",
    staleNotice = "SYN-STALE-NOTICE",
    emptyNotice = "SYN-EMPTY-NOTICE",
    nameLabel = "SYN-NAME",
    otLabel = "SYN-OT",
    speedName = "SYN-SPEED",
    powerName = "SYN-POWER",
    skillName = "SYN-SKILL",
    staminaName = "SYN-STAMINA",
    jumpName = "SYN-JUMP",
  }
end

---@return table<string, unknown> the generated text section over the test inks
local function generatedText()
  local roles = { slot13 = triple({ 255, 255, 255 }, { 107, 107, 107 }) }
  for name, ink in pairs(INKS) do
    roles[name] = ink
  end
  local templates = {
    nickname = { segments = { { kind = "nickname", field = 0 } } },
    itemName = { segments = { { kind = "item", field = 0 } } },
    levelNumber = { segments = { { kind = "number", field = 0 } } },
    cancelButton = { alignment = "center", segments = { { kind = "text", value = "SYN-CANCEL" } } },
  }
  return { labels = generatedLabels(), templates = templates, roles = roles }
end

---@return table<string, unknown> the semantic test family in produced shape
local function manifest()
  local family = {
    schema = "g4-summary-manifest-v2",
    paneSize = { width = 256, height = 192 },
    groups = {
      info = { main = { map = 1 }, sub = { normal = 2, restricted = 3 } },
      skills = { main = { map = 4 }, sub = { normal = 5, restricted = 6 } },
      performance = { main = { map = 7, locked = 8 }, sub = { normal = 9 } },
    },
    windows = { fixed = fixedWindows(0), groups = groupWindows() },
    visuals = {
      ["backdrop1"] = { image = "syn/backdrop1.png", width = 256, height = 192 },
      ["backdrop2"] = { image = "syn/backdrop2.png", width = 256, height = 192 },
      ["backdrop3"] = { image = "syn/backdrop3.png", width = 256, height = 192 },
      ["backdrop4"] = { image = "syn/backdrop4.png", width = 256, height = 192 },
      ["backdrop5"] = { image = "syn/backdrop5.png", width = 256, height = 192 },
      ["backdrop6"] = { image = "syn/backdrop6.png", width = 256, height = 192 },
      ["backdrop7"] = { image = "syn/backdrop7.png", width = 256, height = 192 },
      ["backdrop9"] = { image = "syn/backdrop9.png", width = 256, height = 192 },
      levelPrefix = { image = "syn/level-prefix.png", width = 16, height = 8 },
      ["hp-empty"] = { image = "syn/hp-empty.png", width = 8, height = 8 },
      ["hp-full"] = { image = "syn/hp-full.png", width = 8, height = 8 },
      ["hp-partials"] = { image = "syn/hp-partials.png", width = 56, height = 8 },
      ["exp-empty"] = { image = "syn/exp-empty.png", width = 8, height = 8 },
      ["exp-full"] = { image = "syn/exp-full.png", width = 8, height = 8 },
      ["exp-partials"] = { image = "syn/exp-partials.png", width = 56, height = 8 },
    },
    sprites = { ballIcons = { center = { x = 0, y = 0 }, icons = {} }, markings = {} },
    hitboxes = {
      touch = {
        memberTouch0 = { top = 38, bottom = 66, left = 165, right = 203 },
        memberTouch1 = { top = 46, bottom = 74, left = 205, right = 243 },
      },
    },
    text = generatedText(),
    palettes = { banks = {} },
    bars = {
      hp = {
        length = 48,
        origin = { x = 80, y = 40 },
        colors = {
          high = { r = 0, g = 255, b = 0 },
          low = { r = 255, g = 255, b = 0 },
          critical = { r = 255, g = 0, b = 0 },
        },
        empty = { image = "syn/hp-empty.png", width = 8, height = 8 },
        full = { image = "syn/hp-full.png", width = 8, height = 8 },
        partials = { image = "syn/hp-partials.png", width = 56, height = 8 },
      },
      exp = {
        length = 56,
        origin = { x = 72, y = 152 },
        colors = {
          high = { r = 0, g = 0, b = 255 },
          low = { r = 0, g = 0, b = 255 },
          critical = { r = 0, g = 0, b = 255 },
        },
        empty = { image = "syn/exp-empty.png", width = 8, height = 8 },
        full = { image = "syn/exp-full.png", width = 8, height = 8 },
        partials = { image = "syn/exp-partials.png", width = 56, height = 8 },
      },
    },
    pictures = {
      SYNM = {
        portrait = "SYNM/f0/male/plain",
        cryDelayTicks = 0,
        samples = {
          {
            durationTicks = 1,
            frameIndex = 0,
            offsetX = 0,
            offsetY = 0,
            scaleX = 1,
            scaleY = 1,
            rotationTurns = 0,
            visible = true,
          },
        },
        terminal = {},
        placement = { offsetX = 0, offsetY = 0 },
      },
      SHEDINJA = {
        portrait = "SHEDINJA/f0/male/plain",
        cryDelayTicks = 0,
        samples = {
          {
            durationTicks = 1,
            frameIndex = 0,
            offsetX = 0,
            offsetY = 0,
            scaleX = 1,
            scaleY = 1,
            rotationTurns = 0,
            visible = true,
          },
        },
        terminal = {},
        placement = { offsetX = 0, offsetY = 0 },
      },
      EGG = {
        visual = "syn/egg.png",
        cryDelayTicks = 0,
        samples = {
          {
            durationTicks = 1,
            frameIndex = 0,
            offsetX = 0,
            offsetY = 0,
            scaleX = 1,
            scaleY = 1,
            rotationTurns = 0,
            visible = true,
          },
        },
        terminal = {},
      },
    },
    ribbons = { entries = {}, initialSpecialDescriptions = {}, descriptionChoices = { base = 1, slots = {} } },
    performance = {},
    dexNumbers = {},
    memo = { conditions = {} },
    sounds = {},
    transitions = {},
  }
  -- Animated cursors, stars, markers, and panel offsets read the same
  -- generated shapes production consumes, grafted here so every pane
  -- draws through the current contract instead of an empty stand-in.
  local sourced = SummaryPresentationFixture.manifest()
  family.sprites = assert(sourced.sprites, "the sourced family carries its sprite roles")
  family.transitions = assert(sourced.transitions, "the sourced family carries its transition tracks")
  for name, record in pairs(assert(sourced.visuals, "the sourced family carries its visuals")) do
    family.visuals[name] = record
  end
  return family
end

---@return table<string, unknown>[] four logical move rows with two learned moves
local function moves()
  return {
    {
      kind = "move",
      moveSlot = 0,
      key = "SYN-TACKLE",
      name = "SYN-TACKLE",
      type = "normal",
      category = "physical",
      powerText = "35",
      accuracyText = "95",
      description = "SYN-CHARGE-DESC",
      pp = 35,
      ppMax = 35,
      ppUps = 0,
    },
    {
      kind = "move",
      moveSlot = 1,
      key = "SYN-GROWL",
      name = "SYN-GROWL",
      type = "normal",
      category = "status",
      powerText = "—",
      accuracyText = "100",
      description = "SYN-GROWL-DESC",
      pp = 40,
      ppMax = 40,
      ppUps = 0,
    },
    { kind = "empty", moveSlot = 2 },
    { kind = "empty", moveSlot = 3 },
  }
end

---@param overrides table<string, unknown>?
---@return table<string, unknown> display-ready facts in produced shape
local function facts(overrides)
  local record = {
    revision = 7,
    contextKey = "test-context",
    slot = 0,
    slotCount = 1,
    roster = { { slot = 0, isEgg = false, iconKey = "SYNM/f0", portraitSelector = "SYNM/f0/male/plain" } },
    isEgg = false,
    identity = {
      species = "SYNM",
      form = 0,
      nickname = "SYNM",
      displayName = "SYNM",
      speciesName = "SYN-SPECIES",
      types = { "grass" },
      otName = "SYN-OT",
      otGender = "female",
      gender = "male",
      shiny = false,
    },
    pictureKey = "SYNM",
    portraitSelector = "SYNM/f0/male/plain",
    iconKey = "SYNM/f0",
    memo = {
      condition = "syn-wild",
      blocks = {
        { line = 1, runs = { { text = "SYN-MET", ink = "ordinary" }, { text = "SYN-SOMEWHERE", ink = "dark" } } },
        { line = 3, runs = { { text = "SYN-THIRD", ink = "ordinary" } } },
      },
    },
    info = {
      dexNumber = 25,
      dexText = "SYN-DEX-025",
      otIdText = "SYN-ID-12345",
      experience = 1000,
      expToNext = 20,
      expBar = { length = 28 },
      heldItem = "SYN-NONE",
      heldItemName = "SYN-NONE",
      ball = "SYN-BALL",
    },
    skills = {
      level = 5,
      currentHp = 20,
      maxHp = 20,
      attack = 11,
      defense = 10,
      speed = 9,
      specialAttack = 12,
      specialDefense = 11,
      ability = "SYN-OVERGROW",
      abilityName = "SYN-OVERGROW",
      abilityDescription = "SYN-BOOSTS-GRASS",
      nature = { up = "attack", down = "defense" },
      hpBar = { length = 48, color = "high" },
    },
    moves = moves(),
    ribbons = {},
    performance = nil,
    indicators = {
      status = "ok",
      pokerus = "none",
      markings = { false, false, false, false, false, false },
      leaves = { false, false, false, false, false },
      crown = false,
      shiny = false,
    },
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      record[key] = value
    end
  end
  return record
end

---@param count integer earned ribbons to project
---@return table<string, unknown>[] earned ribbon facts with path art records
local function earnedRibbons(count)
  local ribbons = {}
  for index = 1, count do
    local key = string.format("SYN-RIBBON-%02d", index)
    ribbons[#ribbons + 1] = {
      key = key,
      name = key,
      description = key .. "-DESC",
      art = {
        image = "syn/ribbon-" .. index .. ".png",
        width = 32,
        height = 32,
        palette = 0,
      },
    }
  end
  return ribbons
end

---@return table<string, unknown>[] five performance rows in display order
local function performanceRows()
  return {
    { stat = "stamina", base = 5, min = 0, max = 10, stars = 6, tone = "above", modifier = 0 },
    { stat = "power", base = 5, min = 0, max = 10, stars = 5, tone = "base", modifier = 0 },
    { stat = "speed", base = 5, min = 0, max = 10, stars = 7, tone = "above", modifier = 0 },
    { stat = "skill", base = 5, min = 0, max = 10, stars = 3, tone = "below", modifier = 0 },
    { stat = "jump", base = 5, min = 0, max = 10, stars = 4, tone = "below", modifier = 0 },
  }
end

---@param record table<string, unknown> facts under test
---@param group string
---@param extra table<string, unknown>?
---@return table<string, unknown> stable controller-shaped status
local function openStatus(record, group, extra)
  local status = {
    open = true,
    mode = "summary",
    group = group,
    phase = "root",
    slot = 0,
    moveSlot = nil,
    reorderSource = nil,
    ribbonIndex = nil,
    ribbonPage = nil,
    notice = nil,
    facts = record,
    pictureEpoch = 0,
    picture = {
      sampleIndex = 1,
      frameIndex = 0,
      offsetX = 0,
      offsetY = 0,
      scaleX = 1,
      scaleY = 1,
      rotationTurns = 0,
      visible = true,
    },
    slide = nil,
    -- Party selections address the root member cursor anchors; detached
    -- selections override this capability explicitly.
    showMemberCursor = true,
  }
  if extra ~= nil then
    for key, value in pairs(extra) do
      status[key] = value
    end
  end
  return status
end

---@param calls table<string, unknown>[] recorded text calls
---@return table<string, unknown> recording generated-font collaborator
local function textDouble(calls)
  local text = {}
  -- Glyph codes are the character bytes, so recorded lines decode back
  -- to their text.
  local function decode(tokens)
    local chars = {}
    for index, token in ipairs(tokens) do
      chars[index] = string.char(token.code)
    end
    return table.concat(chars)
  end
  function text:textWidth(value)
    return #value * 6
  end
  function text:drawLineWithPalette(tokens, x, y, palette)
    assert(type(palette) == "table", "summary text draws through palette roles")
    assert(type(palette.foreground) == "table", "palette roles carry foreground")
    assert(type(palette.shadow) == "table", "palette roles carry shadow")
    assert(type(palette.background) == "table", "palette roles carry background")
    local value = decode(tokens)
    calls[#calls + 1] = { value = value, tokens = tokens, x = x, y = y, palette = palette, width = #value * 6 }
  end
  function text:drawLineWithColorVariants(tokens, x, y, variants, background)
    calls[#calls + 1] = { value = decode(tokens), tokens = tokens, x = x, y = y, variants = variants }
  end
  text.fontDef = {
    charmap = setmetatable({}, {
      __index = function(_, char)
        return char:byte()
      end,
    }),
  }
  return text
end

---@return table<string, unknown> roster icon provider over one dummy image
local function iconDouble()
  local image = { id = "icon-image", setFilter = function() end }
  local icons = {}
  function icons:image(_)
    return image
  end
  function icons:handleFor(_)
    return { image = image, kind = "rgba8", width = 32, height = 32 }
  end
  function icons:quadFor(key)
    return { key = key }
  end
  function icons:dimensions(_)
    return { width = 32, height = 32 }
  end
  return icons
end

---@param calls table<string, unknown> recorded portrait reads
---@return table<string, unknown> portrait provider over one dummy image
local function portraitDouble(calls)
  local image = { id = "portrait-image", setFilter = function() end }
  local portraits = {}
  function portraits:image(selector)
    calls.images[#calls.images + 1] = selector
    return image
  end
  function portraits:handleFor(selector)
    calls.images[#calls.images + 1] = selector
    return { image = image, kind = "rgba8", width = 80, height = 80 }
  end
  function portraits:quadFor(selector, frameIndex)
    calls.quads[#calls.quads + 1] = { selector = selector, frameIndex = frameIndex }
    return { selector = selector, frameIndex = frameIndex }
  end
  function portraits:dimensions(_)
    return { width = 80, height = 80 }
  end
  return portraits
end

---@return table<string, unknown> recording picture shader double
local function shaderDouble()
  local shader = { sends = {} }
  function shader:send(name, value)
    self.sends[#self.sends + 1] = { name = name, value = value }
  end
  return shader
end

---@param family table<string, unknown> semantic test family
---@param realized table<string, table<string, unknown>>? realized images by visual name and path
---@return table<string, table<string, unknown>> images keyed by visual name and image path
local function realizeVisuals(family, realized)
  realized = realized or {}
  local visuals = assert(family.visuals, "the test family carries visuals")
  for name, record in pairs(visuals) do
    assert(type(record) == "table", "visuals are records")
    local image = { id = "visual:" .. name }
    realized[name] = image
    local path = assert(record.image, "visuals carry their image path")
    realized[path] = image
  end
  return realized
end

---@param family table<string, unknown>
---@param text table<string, unknown>
---@param portraits table<string, unknown>
---@param shader table<string, unknown>
---@param realized table<string, table<string, unknown>>
---@param lookups table<string, unknown>[]
---@return table<string, unknown> ready-bundle-shaped test bundle
local function readyBundle(family, text, portraits, shader, realized, lookups)
  local assets = {
    manifest = family,
    portraits = portraits,
    text = text,
    shader = shader,
    icons = iconDouble(),
    moveIcons = MoveIconFixture.manifest(),
  }
  function assets.visualImage(name)
    lookups[#lookups + 1] = { kind = "visual", name = name }
    local visuals = assert(family.visuals, "the test family carries visuals")
    if visuals[name] == nil then
      return nil
    end
    local image = realized[name]
    assert(image ~= nil, "visual " .. name .. " is not prepared")
    return image
  end
  function assets.imageForPath(path)
    lookups[#lookups + 1] = { kind = "path", name = path }
    if realized[path] == nil and path:sub(1, #MoveIconCache.assetDir()) == MoveIconCache.assetDir() then
      realized[path] = { id = "move-icon:" .. path }
    end
    local image = realized[path]
    assert(image ~= nil, "no prepared image for path " .. tostring(path))
    return image
  end
  return assets
end

---@return FakeGraphics, table<string, unknown>, table<string, unknown>, table<string, unknown>, table<string, unknown>, SummaryRenderer
local function composition()
  local graphics = FakeGraphics.new({})
  local textCalls = {}
  local portraitCalls = { images = {}, quads = {} }
  local text = textDouble(textCalls)
  local portraits = portraitDouble(portraitCalls)
  local shader = shaderDouble()
  local renderer = SummaryRenderer.new({ graphics = graphics, text = text })
  return graphics, textCalls, portraitCalls, portraits, shader, renderer
end

---@param family table<string, unknown>
---@param record table<string, unknown>?
---@return table<string, string> every generated word the renderer may print
local function generatedCorpus(family, record)
  local words = {}
  local function add(value)
    if type(value) == "string" then
      words[#words + 1] = value
    elseif type(value) == "number" then
      words[#words + 1] = tostring(value)
    elseif type(value) == "table" then
      for _, entry in pairs(value) do
        add(entry)
      end
    end
  end
  local text = assert(family.text, "the test family carries text")
  add(assert(text.labels, "text carries labels"))
  local templates = assert(text.templates, "text carries templates")
  for _, template in pairs(templates) do
    if type(template) == "table" and type(template.segments) == "table" then
      for _, segment in ipairs(template.segments) do
        if type(segment) == "table" and type(segment.value) == "string" then
          words[#words + 1] = segment.value
        end
      end
    end
  end
  if record ~= nil then
    add(record)
  end
  return words
end

---@param value string drawn line under test
---@param corpus table<string, string> allowed generated wording
---@param what string assertion owner
local function assertGenerated(value, corpus, what)
  for word in tostring(value):gmatch("%S+") do
    local allowed = false
    for _, source in ipairs(corpus) do
      if source:find(word, 1, true) ~= nil then
        allowed = true
        break
      end
    end
    Assert.isTrue(allowed, what .. " prints only generated wording; found " .. word)
  end
end

---@param drawn table<string, unknown> recorded palette triple
---@param role table<string, unknown> compiled text role
---@return boolean matches
local function roleMatches(drawn, role)
  for _, class in ipairs({ "foreground", "shadow", "background" }) do
    local got = drawn[class]
    local want = role[class]
    if type(got) ~= "table" or type(want) ~= "table" then
      return false
    end
    if got.r ~= want.r or got.g ~= want.g or got.b ~= want.b then
      return false
    end
    local wantAlpha = want.a
    if type(wantAlpha) == "number" and wantAlpha > 1 then
      wantAlpha = wantAlpha / 255
    end
    if got.a ~= wantAlpha then
      return false
    end
  end
  return true
end

---@param calls table<string, unknown>[] recorded text calls
---@param window table<string, unknown> semantic window role
---@return table<string, unknown>[] calls starting inside the role rect
local function callsInWindow(calls, window)
  local rect = assert(window.rect, "window roles carry rects")
  local found = {}
  for _, call in ipairs(calls) do
    if
      type(call.x) == "number"
      and type(call.y) == "number"
      and call.x >= rect.x
      and call.x < rect.x + rect.width
      and call.y >= rect.y
      and call.y < rect.y + rect.height
    then
      found[#found + 1] = call
    end
  end
  return found
end

---@param calls table<string, unknown>[] recorded text calls
---@param window table<string, unknown> semantic window role
---@param fragment string required value fragment
---@param family table<string, unknown> semantic test family
---@param expected table<string, unknown>? exact ink triple replacing the window palette triple
---@return table<string, unknown> the matching call
local function assertRoleValue(calls, window, fragment, family, expected)
  local found = nil
  for _, call in ipairs(callsInWindow(calls, window)) do
    if tostring(call.value):find(fragment, 1, true) ~= nil then
      found = call
    end
  end
  Assert.notNil(found, "the named role draws its value " .. fragment)
  assert(found ~= nil, "role values draw above")
  local roles = assert(assert(family.text, "the test family carries text").roles, "text carries roles")
  local want = expected
  if want == nil then
    want = assert(roles["slot" .. window.palette], "window palettes resolve through text roles")
  end
  Assert.isTrue(roleMatches(found.palette, want), "role text carries its expected triple")
  return found
end

---@param value unknown
---@return unknown deep copy for mutation checks
local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, entry in pairs(value) do
    copy[deepCopy(key)] = deepCopy(entry)
  end
  return copy
end

function T.info_and_memo_draw_through_named_roles_with_generated_copy()
  local _, textCalls, _, portraits, shader, renderer = composition()
  local family = manifest()
  local record = facts()
  local realized = realizeVisuals(family)
  local lookups = {}
  local text = textDouble(textCalls)
  local bundle = readyBundle(family, text, portraits, shader, realized, lookups)
  local corpus = generatedCorpus(family, record)
  renderer:drawPane(openStatus(record, "info"), "main", bundle)
  renderer:drawPane(openStatus(record, "info"), "sub", bundle)
  Assert.isTrue(#textCalls > 0, "info panes draw role text")
  local groups = assert(assert(family.windows, "the family carries windows").groups, "windows carry groups")
  local info = assert(groups.info, "groups carry info")
  local main = assert(info.main, "info carries main roles")
  local sub = assert(info.sub, "info carries sub roles")
  local memoBody = assert(main.memoBody, "info main carries its memo body")
  local memoRect = assert(memoBody.rect, "memo roles carry rects")
  local blockLines = {}
  for _, call in ipairs(callsInWindow(textCalls, memoBody)) do
    blockLines[#blockLines + 1] = call
  end
  Assert.equal(#blockLines, 3, "memo runs draw once each in run order")
  Assert.equal(blockLines[1].value, "SYN-MET", "the first run keeps its text")
  Assert.equal(blockLines[2].value, "SYN-SOMEWHERE", "the second run keeps its text")
  Assert.equal(blockLines[3].value, "SYN-THIRD", "the later block keeps its text")
  Assert.equal(blockLines[1].y, memoRect.y, "the first block keeps its source line")
  Assert.equal(blockLines[2].y, memoRect.y, "runs on one line share its source row")
  Assert.equal(blockLines[3].y, memoRect.y + 2 * LINE_STEP, "the later block keeps its source line")
  Assert.equal(blockLines[1].x, memoRect.x + PAD_X, "memo lines keep their source padding")
  Assert.isTrue(blockLines[2].x >= blockLines[1].x, "later runs never move before earlier runs")
  local textRoles = assert(assert(family.text, "the family carries text").roles, "text carries roles")
  Assert.isTrue(roleMatches(blockLines[1].palette, textRoles.ordinary), "the first run keeps its ink")
  Assert.isTrue(roleMatches(blockLines[2].palette, textRoles.dark), "the second run keeps its ink")
  assertRoleValue(textCalls, sub.dexNumber, "SYN-DEX-025", family, family.text.roles.dark)
  assertRoleValue(textCalls, sub.speciesName, "SYN-SPECIES", family)
  assertRoleValue(textCalls, sub.otName, "SYN-OT", family, family.text.roles.female)
  assertRoleValue(textCalls, sub.idNumber, "SYN-ID-12345", family)
  assertRoleValue(textCalls, sub.expPoints, "1000", family)
  assertRoleValue(textCalls, sub.expToNext, "20", family)
  for _, call in ipairs(textCalls) do
    if call.value ~= nil then
      assertGenerated(call.value, corpus, "info panes")
    end
  end
end

-- Each group prints its static titles and labels through the fixed
-- window roles; the header and the exit label stay on every group, and
-- eggs hide the identity labels.
function T.static_labels_draw_through_fixed_roles()
  local family = manifest()
  local fixed = family.windows.fixed
  local function drawn(record, group, pane)
    local _, textCalls, _, portraits, shader, renderer = composition()
    local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realizeVisuals(family), {})
    renderer:drawPane(openStatus(record, group), pane, bundle)
    return textCalls
  end
  local record = facts()
  local main = drawn(record, "info", "main")
  assertRoleValue(main, fixed.trainerMemoTitle, "SYN-MEMO", family)
  assertRoleValue(main, fixed.itemLabel, "SYN-ITEM", family)
  assertRoleValue(main, fixed.itemName, "SYN-NONE", family, family.text.roles.dark)
  assertRoleValue(main, fixed.nickname, "SYNM", family)
  local level = assertRoleValue(main, fixed.level, "5", family, family.text.roles.dark)
  Assert.equal(level.x, fixed.level.rect.x + 16, "the level number follows its prefix glyph")
  assertRoleValue(main, fixed.nickname, "SYN-MALE", family, family.text.roles.male)
  local sub = drawn(record, "info", "sub")
  assertRoleValue(sub, fixed.infoTab, "SYN-INFO", family)
  assertRoleValue(sub, fixed.dexNoLabel, "SYN-DEX", family)
  assertRoleValue(sub, fixed.exitLabel, "SYN-CANCEL", family)
  local skills = drawn(record, "skills", "main")
  assertRoleValue(skills, fixed.skillsTitle, "SYN-SKILLS", family)
  assertRoleValue(skills, fixed.abilityLabel, "SYN-ABILITY", family)
  assertRoleValue(drawn(record, "skills", "sub"), fixed.movesTab, "SYN-MOVES", family)
  local ribbons = drawn(record, "performance", "sub")
  assertRoleValue(ribbons, fixed.ribbonsTab, "SYN-RIBBONS-TAB", family)
  assertRoleValue(ribbons, fixed.ribbonsCountLabel, "SYN-RIBBONS", family, family.text.roles.dark)
  local egg = facts({ isEgg = true })
  local eggSub = drawn(egg, "info", "sub")
  for _, call in ipairs(eggSub) do
    Assert.isTrue(call.value ~= "SYN-DEX" and call.value ~= "SYN-INFO", "eggs hide the identity labels")
  end
  assertRoleValue(eggSub, fixed.exitLabel, "SYN-CANCEL", family)
end

function T.egg_info_subpane_skips_the_cleared_identity_windows()
  local record = facts({ isEgg = true })
  record.identity.speciesName = nil
  record.identity.types = nil
  record.info.dexText = nil
  local _, textCalls, _, portraits, shader, renderer = composition()
  local family = manifest()
  local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realizeVisuals(family), {})
  local ok, err = pcall(renderer.drawPane, renderer, openStatus(record, "info"), "sub", bundle)
  Assert.isTrue(ok, "an egg info sub-pane draws without the cleared identity facts: " .. tostring(err))
end

function T.unrelated_entries_never_move_placed_content()
  local _, firstCalls, _, firstPortraits, firstShader, firstRenderer = composition()
  local family = manifest()
  local record = facts()
  local firstBundle =
    readyBundle(family, textDouble(firstCalls), firstPortraits, firstShader, realizeVisuals(family), {})
  firstRenderer:drawPane(openStatus(record, "info"), "sub", firstBundle)
  local _, secondCalls, _, secondPortraits, secondShader, secondRenderer = composition()
  local reordered = manifest()
  local reorderedFixed = {}
  local fixedNames = {}
  for name in pairs(assert(reordered.windows, "the family carries windows").fixed) do
    fixedNames[#fixedNames + 1] = name
  end
  table.sort(fixedNames, function(a, b)
    return tostring(a) > tostring(b)
  end)
  for _, name in ipairs(fixedNames) do
    reorderedFixed[name] = reordered.windows.fixed[name]
  end
  reorderedFixed.extraUnrelated = role("sub", 200, 160, 40, 16)
  reordered.windows.fixed = reorderedFixed
  local reorderedGroups = {
    info = { main = {}, sub = {} },
    skills = reordered.windows.groups.skills,
    performance = reordered.windows.groups.performance,
  }
  local infoRoles = {}
  for name in pairs(reordered.windows.groups.info.sub) do
    infoRoles[#infoRoles + 1] = name
  end
  table.sort(infoRoles, function(a, b)
    return tostring(a) > tostring(b)
  end)
  for _, name in ipairs(infoRoles) do
    reorderedGroups.info.sub[name] = reordered.windows.groups.info.sub[name]
  end
  reorderedGroups.info.main = reordered.windows.groups.info.main
  reordered.windows.groups = reorderedGroups
  local secondBundle =
    readyBundle(reordered, textDouble(secondCalls), secondPortraits, secondShader, realizeVisuals(reordered), {})
  secondRenderer:drawPane(openStatus(record, "info"), "sub", secondBundle)
  Assert.equal(#firstCalls, #secondCalls, "reordered entries draw the same calls")
  for index, call in ipairs(firstCalls) do
    local other = secondCalls[index]
    Assert.equal(other.value, call.value, "reordered entries keep call " .. index .. " wording")
    Assert.equal(other.x, call.x, "reordered entries keep call " .. index .. " x")
    Assert.equal(other.y, call.y, "reordered entries keep call " .. index .. " y")
  end
end

function T.skills_values_nature_inks_and_move_rows_use_native_roles()
  local _, textCalls, _, portraits, shader, renderer = composition()
  local family = manifest()
  local record = facts()
  local text = textDouble(textCalls)
  local bundle = readyBundle(family, text, portraits, shader, realizeVisuals(family), {})
  local corpus = generatedCorpus(family, record)
  renderer:drawPane(openStatus(record, "skills"), "main", bundle)
  local groups = assert(assert(family.windows, "the family carries windows").groups, "windows carry groups")
  local skills = assert(groups.skills, "groups carry skills")
  local main = assert(skills.main, "skills carries main roles")
  local textRoles = assert(assert(family.text, "the family carries text").roles, "text carries roles")
  local fixed = family.windows.fixed
  assertRoleValue(textCalls, fixed.attackLabel, "SYN-ATTACK", family, textRoles.statRaised)
  assertRoleValue(textCalls, fixed.defenseLabel, "SYN-DEFENSE", family, textRoles.statLowered)
  assertRoleValue(textCalls, fixed.speedLabel, "SYN-SPEED", family)
  local attack = assertRoleValue(textCalls, main.attackValue, "11", family)
  Assert.equal(attack.x + attack.width, main.attackValue.rect.x + main.attackValue.rect.width, "stats align right")
  assertRoleValue(textCalls, main.speedValue, "9", family)
  local health = callsInWindow(textCalls, main.hpValue)
  Assert.equal(#health, 3, "health prints its current value, separator, and maximum")
  Assert.equal(health[1].value, "/", "the separator centers first")
  Assert.equal(health[2].value, "20", "the current value ends at the separator")
  Assert.equal(health[2].x + health[2].width, health[1].x, "the current value ends where the separator starts")
  Assert.equal(health[3].x, health[1].x + health[1].width, "the maximum starts where the separator ends")
  assertRoleValue(textCalls, main.abilityName, "SYN-OVERGROW", family)
  assertRoleValue(textCalls, main.abilityDescription, "SYN-BOOSTS-GRASS", family)
  local detail = openStatus(record, "skills", { phase = "move_detail", moveSlot = 0 })
  renderer:drawPane(detail, "sub", bundle)
  local sub = assert(skills.sub, "skills carries sub roles")
  local firstRow = assertRoleValue(textCalls, sub.moveRow0, "SYN-TACKLE", family)
  Assert.equal(firstRow.x, sub.moveRow0.rect.x + 1, "move names keep their source inset")
  assertRoleValue(textCalls, sub.moveRow0, "SYN-PP", family)
  assertRoleValue(textCalls, sub.moveRow0, "35", family)
  assertRoleValue(textCalls, sub.moveRow1, "SYN-GROWL", family)
  assertRoleValue(textCalls, sub.detailPower, "35", family)
  assertRoleValue(textCalls, sub.detailAccuracy, "95", family)
  assertRoleValue(textCalls, fixed.categoryLabel, "SYN-CATEGORY", family)
  assertRoleValue(textCalls, fixed.powerLabel, "SYN-POWER", family)
  assertRoleValue(textCalls, fixed.accuracyLabel, "SYN-ACCURACY", family)
  assertRoleValue(textCalls, sub.detailDescription, "SYN-CHARGE-DESC", family)
  for _, call in ipairs(textCalls) do
    if call.value ~= nil then
      Assert.isTrue(call.value ~= "-", "empty rows never print an invented dash")
      assertGenerated(call.value, corpus, "skills panes")
    end
  end
end

function T.move_reorder_picker_and_footer_keep_native_roles()
  local graphics, textCalls, _, portraits, shader, renderer = composition()
  local family = manifest()
  local record = facts()
  local text = textDouble(textCalls)
  local bundle = readyBundle(family, text, portraits, shader, realizeVisuals(family), {})
  record.prospectiveMove = {
    kind = "move",
    moveSlot = 4,
    key = "SYN-NEWLEAF",
    name = "SYN-NEWLEAF",
    type = "grass",
    category = "physical",
    powerText = "55",
    accuracyText = "95",
    description = "SYN-NEW-DESC",
    pp = 25,
    ppMax = 25,
    ppUps = 0,
  }
  local corpus = generatedCorpus(family, record)
  local reorder = openStatus(record, "skills", { phase = "move_reorder", moveSlot = 0, reorderSource = 1 })
  renderer:drawPane(reorder, "sub", bundle)
  local sub = assert(
    assert(
      assert(assert(family.windows, "the family carries windows").groups, "windows carry groups").skills,
      "groups carry skills"
    ).sub,
    "skills carries sub roles"
  )
  assertRoleValue(textCalls, sub.moveRow0, "SYN-TACKLE", family)
  assertRoleValue(textCalls, sub.moveRow1, "SYN-GROWL", family)
  Assert.equal(#callsInWindow(textCalls, sub.moveFooter), 0, "the source prints no move footer")
  local picker = openStatus(record, "skills", { mode = "move_pick", moveSlot = 1 })
  renderer:drawPane(picker, "sub", bundle)
  local preview = callsInWindow(textCalls, sub.prospectiveRow)
  Assert.isTrue(#preview >= 1, "the picker keeps its preview role")
  assertRoleValue(textCalls, sub.prospectiveRow, "SYN-NEWLEAF", family)
  for _, call in ipairs(preview) do
    Assert.isTrue(
      tostring(call.value):find("SYN-GROWL", 1, true) == nil,
      "the prospective row never copies the pointed learned move"
    )
  end
  assertRoleValue(textCalls, sub.detailDescription, "SYN-GROWL-DESC", family)
  assertRoleValue(textCalls, sub.detailAccuracy, "100", family)
  local prospectivePicker = openStatus(record, "skills", { mode = "move_pick", moveSlot = 4 })
  renderer:drawPane(prospectivePicker, "sub", bundle)
  assertRoleValue(textCalls, sub.prospectiveRow, "SYN-NEWLEAF", family)
  assertRoleValue(textCalls, sub.detailDescription, "SYN-NEW-DESC", family)
  assertRoleValue(textCalls, sub.detailPower, "55", family)
  local confirming = openStatus(record, "skills", { mode = "move_pick", moveSlot = 1, phase = "picker_confirm" })
  for index = #textCalls, 1, -1 do
    textCalls[index] = nil
  end
  renderer:drawPane(confirming, "sub", bundle)
  assertRoleValue(textCalls, sub.detailDescription, "SYN-GROWL-DESC", family)
  assertRoleValue(textCalls, sub.detailAccuracy, "100", family)
  assertRoleValue(textCalls, sub.moveFooter, "SYN-FORGET", family)
  Assert.equal(#callsInWindow(textCalls, sub.prospectiveRow), 0, "the forget confirm clears the prospective row")
  for _, call in ipairs(textCalls) do
    if call.value ~= nil then
      Assert.isTrue(call.value ~= "-", "empty rows never print an invented dash")
    end
  end
  preview = callsInWindow(textCalls, sub.prospectiveRow)
  for _, call in ipairs(textCalls) do
    local inPreview = false
    for _, seen in ipairs(preview) do
      if seen == call then
        inPreview = true
      end
    end
    if call.value ~= nil and not inPreview then
      assertGenerated(call.value, corpus, "move flows")
    end
  end
  for _, rectangle in ipairs(graphics.rectangles) do
    Assert.equal(rectangle.w, SummaryRenderer.PANE_WIDTH, "no chrome rectangle replaces a mapped visual")
    Assert.equal(rectangle.h, SummaryRenderer.PANE_HEIGHT, "no chrome rectangle replaces a mapped visual")
  end
end

function T.move_notices_use_generated_warnings()
  local _, textCalls, _, portraits, shader, renderer = composition()
  local family = manifest()
  local record = facts()
  local text = textDouble(textCalls)
  local bundle = readyBundle(family, text, portraits, shader, realizeVisuals(family), {})
  local labels = assert(assert(family.text, "the family carries text").labels, "text carries labels")
  renderer:drawPane(
    openStatus(record, "skills", { phase = "move_detail", moveSlot = 0, notice = { reason = "hm" } }),
    "sub",
    bundle
  )
  local warned = false
  for _, call in ipairs(textCalls) do
    if call.value == labels.hmWarning then
      warned = true
    end
  end
  Assert.isTrue(warned, "the held-move notice prints the generated warning")
  for _, call in ipairs(textCalls) do
    if call.value ~= nil and call.value ~= "" then
      Assert.isTrue(tostring(call.value):find("forgotten", 1, true) == nil, "notices never fall back to invented prose")
    end
  end
end

function T.performance_and_ribbons_render_paged_source_state()
  local graphics, textCalls, _, portraits, shader, renderer = composition()
  local family = manifest()
  local ribbons = earnedRibbons(12)
  local record = facts({ performance = performanceRows(), ribbons = ribbons })
  local realized = realizeVisuals(family)
  for _, ribbon in ipairs(ribbons) do
    local art = assert(ribbon.art, "ribbons carry art")
    local image = { id = "ribbon:" .. tostring(ribbon.key) }
    realized[assert(art.image, "art carries its path")] = image
  end
  local text = textDouble(textCalls)
  local lookups = {}
  local bundle = readyBundle(family, text, portraits, shader, realized, lookups)
  local corpus = generatedCorpus(family, record)
  renderer:drawPane(openStatus(record, "performance"), "main", bundle)
  local labels = assert(assert(family.text, "the family carries text").labels, "text carries labels")
  local groups = assert(assert(family.windows, "the family carries windows").groups, "windows carry groups")
  local performance = assert(groups.performance, "groups carry performance")
  local main = assert(performance.main, "performance carries main roles")
  for _, stat in ipairs({ "speed", "power", "skill", "stamina", "jump" }) do
    local window = assert(main[stat], "performance carries its " .. stat .. " role")
    assertRoleValue(textCalls, window, labels[stat .. "Name"], family)
  end
  local levelRect = family.windows.fixed.level.rect
  for _, call in ipairs(textCalls) do
    -- The header's level number is the one numeral the main pane prints.
    local inLevel = call.x >= levelRect.x and call.x < levelRect.x + levelRect.width and call.y == levelRect.y
    if call.value ~= nil and not inLevel then
      Assert.isTrue(tostring(call.value):find("%d") == nil, "performance prints no numeric debug text")
      assertGenerated(call.value, corpus, "performance panes")
    end
  end
  local status = openStatus(record, "performance", { phase = "ribbon_detail", ribbonIndex = 10, ribbonPage = 1 })
  renderer:drawPane(status, "sub", bundle)
  local sub = assert(performance.sub, "performance carries sub roles")
  assertRoleValue(textCalls, sub.ribbonCount, "12", family)
  assertRoleValue(textCalls, sub.ribbonName, "SYN-RIBBON-11", family)
  assertRoleValue(textCalls, sub.ribbonDescription, "SYN-RIBBON-11-DESC", family)
  for _, call in ipairs(textCalls) do
    if call.value ~= nil then
      local value = tostring(call.value)
      for index = 1, 12 do
        if index ~= 11 then
          local other = string.format("SYN-RIBBON-%02d", index)
          Assert.isTrue(value:find(other, 1, true) == nil, "only the selected ribbon names its text roles")
        end
      end
      assertGenerated(value, corpus, "ribbon panes")
    end
  end
  local drawnImages = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.image ~= nil and draw.image.id ~= nil then
      drawnImages[tostring(draw.image.id)] = true
    end
  end
  Assert.isTrue(drawnImages["ribbon:SYN-RIBBON-10"] == true, "the page draws its first cell art")
  Assert.isTrue(drawnImages["ribbon:SYN-RIBBON-12"] == true, "the page draws its last cell art")
  Assert.isTrue(drawnImages["ribbon:SYN-RIBBON-01"] == nil, "off-page art never draws")
end

function T.portrait_draw_uses_the_exact_supplied_selector()
  local _, textCalls, portraitCalls, portraits, shader, renderer = composition()
  local family = manifest()
  local record = facts({
    pictureKey = "SHEDINJA",
    portraitSelector = "SHEDINJA/f0/male/plain",
    identity = {
      species = "SHEDINJA",
      form = 0,
      nickname = "SHEDINJA",
      displayName = "SHEDINJA",
      speciesName = "SYN-SHEDINJA",
      types = { "ghost" },
      otName = "SYN-OT",
      gender = "genderless",
      shiny = false,
    },
  })
  local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realizeVisuals(family), {})
  local ok, err = pcall(renderer.drawPane, renderer, openStatus(record, "info"), "main", bundle)
  Assert.equal(portraitCalls.images[1], "SHEDINJA/f0/male/plain", "genderless mons keep their declared variant")
  Assert.isTrue(ok, "exact selectors draw: " .. tostring(err))
  local _, shinyCalls, shinyPortraits, shinyProvider, shinyShader, shinyRenderer = composition()
  local shinyFacts = facts({
    pictureKey = "SYNM",
    portraitSelector = "SYNM/f1/female/shiny",
    identity = {
      species = "SYNM",
      form = 1,
      nickname = "SYNM",
      displayName = "SYNM",
      speciesName = "SYN-SPECIES",
      types = { "grass" },
      otName = "SYN-OT",
      gender = "female",
      shiny = true,
    },
  })
  local shinyBundle =
    readyBundle(family, textDouble(shinyCalls), shinyProvider, shinyShader, realizeVisuals(family), {})
  shinyRenderer:drawPane(openStatus(shinyFacts, "info"), "main", shinyBundle)
  Assert.equal(shinyPortraits.images[1], "SYNM/f1/female/shiny", "alternate shiny forms keep their selector")
end

function T.nonzero_palette_blend_reaches_the_shader_unchanged()
  local graphics, textCalls, _, portraits, _, renderer = composition()
  local previousShader = { id = "previous-shader" }
  graphics.setShader(previousShader)
  graphics.setColor(0.2, 0.3, 0.4, 1)
  graphics.setScissor(1, 2, 3, 4)
  local family = manifest()
  local record = facts()
  local shader = shaderDouble()
  local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realizeVisuals(family), {})
  local status = openStatus(record, "info", {
    picture = {
      sampleIndex = 1,
      frameIndex = 0,
      offsetX = 2,
      offsetY = -3,
      scaleX = 2,
      scaleY = 0.5,
      rotationTurns = 0.25,
      visible = true,
      paletteBlend = { target = { r = 31, g = 0, b = 15 }, coefficient = 8 },
    },
  })
  local ok, err = pcall(renderer.drawPane, renderer, status, "main", bundle)
  local target, coefficient = nil, nil
  for _, send in ipairs(shader.sends) do
    if send.name == "u_target" then
      target = send.value
    elseif send.name == "u_coefficient" then
      coefficient = send.value
    end
  end
  Assert.deepEqual(target, { 31, 0, 15 }, "blends carry the unnormalized target")
  Assert.equal(coefficient, 8, "blends carry the source coefficient")
  Assert.isTrue(ok, "blended pictures draw: " .. tostring(err))
  local pictureDraw = nil
  for _, draw in ipairs(graphics.draws) do
    if draw.image ~= nil and draw.image.id == "portrait-image" then
      pictureDraw = draw
    end
  end
  Assert.notNil(pictureDraw, "the main pane draws its picture")
  assert(pictureDraw ~= nil, "pictures draw above")
  Assert.equal(pictureDraw.x, 210, "the frame centers on its anchor plus offsets")
  Assert.equal(pictureDraw.y, 101, "the frame centers on its anchor plus offsets")
  local red, green, blue, alpha = graphics.getColor()
  Assert.deepEqual({ red, green, blue, alpha }, { 0.2, 0.3, 0.4, 1 }, "draws restore the caller color")
  Assert.equal(graphics.getShader(), previousShader, "draws restore the caller shader")
  local sx, sy, sw, sh = graphics.getScissor()
  Assert.deepEqual({ sx, sy, sw, sh }, { 1, 2, 3, 4 }, "draws restore the caller scissor")
  local unblended = FakeGraphics.new({})
  local unblendedShader = shaderDouble()
  local unblendedText = textDouble({})
  local plainRenderer = SummaryRenderer.new({ graphics = unblended, text = unblendedText })
  local plainBundle = readyBundle(family, unblendedText, portraits, unblendedShader, realizeVisuals(family), {})
  plainRenderer:drawPane(openStatus(record, "info"), "main", plainBundle)
  Assert.equal(#unblendedShader.sends, 0, "absent blends never bind the shader")
end

function T.required_resource_failures_restore_graphics_state()
  local graphics, textCalls, _, portraits, shader, renderer = composition()
  graphics.setColor(0.2, 0.3, 0.4, 1)
  local family = manifest()
  local strict = {
    manifest = family,
    portraits = portraits,
    text = textDouble(textCalls),
    shader = shader,
    icons = iconDouble(),
    moveIcons = MoveIconFixture.manifest(),
  }
  function strict.visualImage(name)
    error("visual " .. tostring(name) .. " is not prepared", 0)
  end
  function strict.imageForPath(path)
    error("no prepared image for path " .. tostring(path), 0)
  end
  local ok, err = pcall(renderer.drawPane, renderer, openStatus(facts(), "info"), "main", strict)
  Assert.isFalse(ok, "missing required resources fail loudly")
  Assert.isTrue(
    tostring(err):find("pane windows", 1, true) ~= nil or tostring(err):find("prepared", 1, true) ~= nil,
    "failures name their missing contract"
  )
  local red, green, blue, alpha = graphics.getColor()
  Assert.deepEqual({ red, green, blue, alpha }, { 0.2, 0.3, 0.4, 1 }, "failures restore the caller color")
end

function T.draws_are_deterministic_and_leave_inputs_untouched()
  local _, firstCalls, _, firstPortraits, firstShader, firstRenderer = composition()
  local family = manifest()
  local record = facts({ performance = performanceRows(), ribbons = earnedRibbons(12) })
  local before = { status = deepCopy(openStatus(record, "performance")), family = deepCopy(family) }
  local firstBundle =
    readyBundle(family, textDouble(firstCalls), firstPortraits, firstShader, realizeVisuals(family), {})
  firstRenderer:drawPane(openStatus(record, "performance"), "main", firstBundle)
  firstRenderer:drawPane(openStatus(record, "performance"), "sub", firstBundle)
  local _, secondCalls, _, secondPortraits, secondShader, secondRenderer = composition()
  local secondBundle =
    readyBundle(family, textDouble(secondCalls), secondPortraits, secondShader, realizeVisuals(family), {})
  secondRenderer:drawPane(openStatus(record, "performance"), "main", secondBundle)
  secondRenderer:drawPane(openStatus(record, "performance"), "sub", secondBundle)
  Assert.equal(#secondCalls, #firstCalls, "repeated draws record the same text")
  for index, call in ipairs(firstCalls) do
    local other = secondCalls[index]
    Assert.equal(other.value, call.value, "repeated draws keep wording")
    Assert.equal(other.x, call.x, "repeated draws keep x")
    Assert.equal(other.y, call.y, "repeated draws keep y")
  end
  Assert.deepEqual(openStatus(record, "performance").picture, before.status.picture, "draws never mutate status")
  Assert.deepEqual(record.memo, before.status.facts.memo, "draws never mutate facts")
  Assert.deepEqual(family.groups, before.family.groups, "draws never mutate the family")
end

function T.hp_bar_tiles_follow_compiled_lengths_and_zero()
  local graphics, textCalls, _, portraits, shader, renderer = composition()
  local family = manifest()
  local realized = realizeVisuals(family)
  local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realized, {})
  renderer:drawPane(openStatus(facts(), "skills"), "main", bundle)
  local full, empty = 0, 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == realized["hp-full"] then
      full = full + 1
    elseif draw.image == realized["hp-empty"] then
      empty = empty + 1
    end
  end
  Assert.equal(full, 6, "full health fills six tiles")
  Assert.equal(empty, 0, "full health leaves no empty tile")
  local faint = facts({
    skills = {
      level = 5,
      currentHp = 0,
      maxHp = 20,
      attack = 11,
      defense = 10,
      speed = 9,
      specialAttack = 12,
      specialDefense = 11,
      ability = "SYN-OVERGROW",
      abilityName = "SYN-OVERGROW",
      abilityDescription = "SYN-BOOSTS-GRASS",
      nature = { up = "attack", down = "defense" },
      hpBar = { length = 0, color = "critical" },
    },
  })
  local graphics2 = FakeGraphics.new({})
  local secondText = textDouble({})
  local renderer2 = SummaryRenderer.new({ graphics = graphics2, text = secondText })
  renderer2:drawPane(
    openStatus(faint, "skills"),
    "main",
    readyBundle(family, secondText, portraits, shader, realized, {})
  )
  local full2, empty2 = 0, 0
  for _, draw in ipairs(graphics2.draws) do
    if draw.image == realized["hp-full"] then
      full2 = full2 + 1
    elseif draw.image == realized["hp-empty"] then
      empty2 = empty2 + 1
    end
  end
  Assert.equal(full2, 0, "fainted health fills no tile")
  Assert.equal(empty2, 6, "fainted health empties every tile")
end

-- Each gauge belongs to one page: health on the skills main pane and
-- experience on the info sub pane, both at their compiled origins.
function T.gauges_draw_on_their_own_page_at_their_compiled_origins()
  local function draws(group, pane, name)
    local graphics, textCalls, _, portraits, shader, renderer = composition()
    local family = manifest()
    local realized = realizeVisuals(family)
    local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realized, {})
    renderer:drawPane(openStatus(facts(), group), pane, bundle)
    local found = {}
    for _, draw in ipairs(graphics.draws) do
      if draw.image == realized[name .. "-full"] or draw.image == realized[name .. "-empty"] then
        found[#found + 1] = draw
      end
    end
    return found, family.bars[name].origin
  end
  local hp, hpOrigin = draws("skills", "main", "hp")
  Assert.equal(hp[1].x, hpOrigin.x, "health starts at its compiled origin x")
  Assert.equal(hp[1].y, hpOrigin.y, "health starts at its compiled origin y")
  local exp, expOrigin = draws("info", "sub", "exp")
  Assert.equal(exp[1].x, expOrigin.x, "experience starts at its compiled origin x")
  Assert.equal(exp[1].y, expOrigin.y, "experience starts at its compiled origin y")
  Assert.equal(#draws("info", "sub", "hp"), 0, "the info page draws no health gauge")
end

function T.hp_bar_tints_follow_filled_pixels_not_tiles()
  local function barSkills(pixels)
    return {
      level = 5,
      currentHp = 20,
      maxHp = 20,
      attack = 11,
      defense = 10,
      speed = 9,
      specialAttack = 12,
      specialDefense = 11,
      ability = "SYN-OVERGROW",
      abilityName = "SYN-OVERGROW",
      abilityDescription = "SYN-BOOSTS-GRASS",
      nature = { up = "attack", down = "defense" },
      hpBar = { length = pixels, color = "high" },
    }
  end
  local function tintOf(pixels)
    local graphics, textCalls, _, portraits, shader, renderer = composition()
    local family = manifest()
    local realized = realizeVisuals(family)
    local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realized, {})
    renderer:drawPane(openStatus(facts({ skills = barSkills(pixels) }), "skills"), "main", bundle)
    local tints = {}
    for _, draw in ipairs(graphics.draws) do
      if draw.image == realized["hp-full"] or draw.image == realized["hp-partials"] then
        local color = assert(draw.color, "bar draws carry their tint")
        tints[#tints + 1] = string.format("%g,%g,%g,%g", color[1], color[2], color[3], color[4])
      end
    end
    Assert.isTrue(#tints > 0, "a non-zero fill draws tinted tiles")
    return tints
  end
  for _, tint in ipairs(tintOf(25)) do
    Assert.equal(tint, "0,1,0,1", "25 of 48 pixels reads the high ink")
  end
  for _, tint in ipairs(tintOf(10)) do
    Assert.equal(tint, "1,1,0,1", "10 of 48 pixels reads the low ink")
  end
  for _, tint in ipairs(tintOf(5)) do
    Assert.equal(tint, "1,0,0,1", "5 of 48 pixels reads the critical ink")
  end
end

function T.picture_centers_on_its_anchor_with_the_playback_transform()
  local graphics, _, portraitCalls, portraits, shader, renderer = composition()
  local family = manifest()
  local bundle = readyBundle(family, textDouble({}), portraits, shader, realizeVisuals(family), {})
  local status = openStatus(facts(), "info", {
    picture = {
      sampleIndex = 1,
      frameIndex = 1,
      offsetX = 2,
      offsetY = -3,
      scaleX = 2,
      scaleY = 0.5,
      rotationTurns = 0.25,
      visible = true,
    },
  })
  renderer:drawPane(status, "main", bundle)
  local pictureDraw = nil
  for _, draw in ipairs(graphics.draws) do
    if draw.image ~= nil and draw.image.id == "portrait-image" then
      pictureDraw = draw
    end
  end
  Assert.notNil(pictureDraw, "the main pane draws its picture")
  assert(pictureDraw ~= nil, "pictures draw above")
  Assert.equal(pictureDraw.x, 210, "the frame centers on 208 plus offsets")
  Assert.equal(pictureDraw.y, 101, "the frame centers on 104 plus offsets")
  Assert.equal(pictureDraw.sx, 2, "horizontal scale applies")
  Assert.equal(pictureDraw.sy, 0.5, "vertical scale applies")
  Assert.isTrue(math.abs(pictureDraw.rotation - math.pi / 2) < 1e-9, "rotation turns convert to radians")
  Assert.deepEqual(
    portraitCalls.quads[1],
    { selector = "SYNM/f0/male/plain", frameIndex = 2 },
    "frames address one-based samples"
  )
end

function T.hidden_pictures_draw_nothing()
  local graphics, _, _, portraits, shader, renderer = composition()
  local family = manifest()
  local bundle = readyBundle(family, textDouble({}), portraits, shader, realizeVisuals(family), {})
  local status = openStatus(facts(), "info", {
    picture = {
      sampleIndex = 1,
      frameIndex = 0,
      offsetX = 0,
      offsetY = 0,
      scaleX = 1,
      scaleY = 1,
      rotationTurns = 0,
      visible = false,
    },
  })
  renderer:drawPane(status, "main", bundle)
  for _, draw in ipairs(graphics.draws) do
    Assert.isTrue(draw.image == nil or draw.image.id ~= "portrait-image", "hidden pictures draw no pixels")
  end
end

function T.closed_statuses_draw_nothing()
  local graphics, _, _, portraits, shader, renderer = composition()
  local family = manifest()
  local closedText = textDouble({})
  local bundle = readyBundle(family, closedText, portraits, shader, realizeVisuals(family), {})
  renderer:drawPane({ open = false }, "main", bundle)
  Assert.equal(#graphics.draws + #graphics.rectangles, 0, "closed panes leave no output")
end

-- Generated color controls split ink runs without inserting text, so
-- the second run starts exactly where the first run's measured width
-- ends. The current renderer adds one measured separator space that
-- the source message never contained.
function T.adjacent_color_runs_share_an_edge_without_separator_space()
  local _, textCalls, _, portraits, shader, renderer = composition()
  local family = manifest()
  local text = textDouble(textCalls)
  local bundle = readyBundle(family, text, portraits, shader, realizeVisuals(family), {})
  local record = facts({
    memo = {
      condition = "syn-adjacent",
      blocks = {
        { line = 1, runs = { { text = "AB", ink = "ordinary" }, { text = "CD", ink = "dark" } } },
      },
    },
  })
  renderer:drawPane(openStatus(record, "info"), "main", bundle)
  local memoBody = assert(
    assert(assert(family.windows, "the family carries windows").groups, "windows carry groups").info,
    "groups carry info"
  ).main
  local rect = assert(assert(memoBody.memoBody, "info main carries its memo body").rect, "memo roles carry rects")
  local memoCalls = {}
  for _, call in ipairs(textCalls) do
    if
      type(call.x) == "number"
      and type(call.y) == "number"
      and call.x >= rect.x
      and call.x < rect.x + rect.width
      and call.y >= rect.y
      and call.y < rect.y + rect.height
    then
      memoCalls[#memoCalls + 1] = call
    end
  end
  Assert.equal(#memoCalls, 2, "adjacent runs draw once each")
  Assert.equal(memoCalls[1].value, "AB", "the first run keeps its text")
  Assert.equal(memoCalls[2].value, "CD", "the second run keeps its text")
  Assert.equal(memoCalls[1].x, rect.x + PAD_X, "the line keeps its source padding")
  Assert.equal(memoCalls[2].x, memoCalls[1].x + memoCalls[1].width, "the second run starts where the first run ends")
end

-- Produced memo lines draw on consecutive baselines: the real memo
-- expansion feeds the real renderer through the fixture family, and
-- every generated break moves the next run down exactly one line step.
-- The memo window and branch placement come from the family itself;
-- only the mon record is test input.
function T.produced_memo_lines_draw_on_consecutive_baselines()
  local SummaryMemo = require("libs.hgss.src.ui.SummaryMemo")
  local SummaryPresentationFixture = require("tests.support.SummaryPresentationFixture")
  local fixture = SummaryPresentationFixture.manifest()
  local mon = {
    isEgg = false,
    fatefulEncounter = false,
    personality = 0,
    friendship = 70,
    ivs = { hp = 1, attack = 1, defense = 1, speed = 1, specialAttack = 1, specialDefense = 1 },
    origin = { game = "heartgold", trainerId = 1, trainerName = "RED", trainerGender = 0 },
    egg = { location = 0 },
    met = {
      location = SummaryPresentationFixture.WILD_LOCATION,
      level = 5,
      date = { year = 2009, month = 3, day = 13 },
    },
  }
  local memo = SummaryMemo.build(mon, true, SummaryPresentationFixture.context(1), fixture)
  Assert.equal(memo.condition, "wildEncounter", "the ordinary wild meeting keeps its branch")
  local branch = nil
  for _, candidate in ipairs(assert(fixture.memo.conditions, "the family carries ordered memo rules")) do
    if candidate.key == memo.condition then
      branch = candidate
    end
  end
  Assert.notNil(branch, "the family carries the selected branch")
  assert(branch ~= nil, "branches select above")
  local segments =
    assert(assert(branch.dateTemplate, "the branch carries its date template").segments, "templates carry segments")
  local breaks = 0
  for _, segment in ipairs(segments) do
    if segment.kind == "lineBreak" then
      breaks = breaks + 1
    end
  end
  Assert.isTrue(breaks >= 1, "the exercised template carries source line breaks")
  local base = assert(branch.lines.date, "the branch places its date line")
  local _, textCalls, _, portraits, shader, renderer = composition()
  local bundle = readyBundle(fixture, textDouble(textCalls), portraits, shader, realizeVisuals(fixture), {})
  local record = facts({
    memo = memo,
    pictureKey = "CHIKORITA",
    portraitSelector = "CHIKORITA/f0/male/plain",
  })
  renderer:drawPane(openStatus(record, "info"), "main", bundle)
  local memoBody = assert(
    assert(assert(fixture.windows, "the family carries windows").groups, "windows carry groups").info,
    "groups carry info"
  ).main
  local rect = assert(assert(memoBody.memoBody, "info main carries its memo body").rect, "memo roles carry rects")
  local drawnY = {}
  for _, call in ipairs(textCalls) do
    if
      type(call.x) == "number"
      and type(call.y) == "number"
      and call.x >= rect.x
      and call.x < rect.x + rect.width
      and call.y >= rect.y
    then
      Assert.isTrue(tostring(call.value):find("\n", 1, true) == nil, "no drawn run carries a newline glyph")
      drawnY[call.y] = true
    end
  end
  for offset = 0, breaks do
    local expected = rect.y + (base + offset - 1) * LINE_STEP
    Assert.isTrue(drawnY[expected] == true, "break " .. offset .. " draws on its own baseline")
  end
end

-- Generated dynamic-chrome vocabulary grafted onto the local synthetic
-- family: windows, labels, bars, and pictures stay exactly as the
-- surrounding coverage shapes them, while sprite roles, transition
-- tracks, and frame visuals take the generated semantic shapes the
-- runtime consumes. Frame visuals resolve through the same realized
-- bundle as every other visual.
local function sourcedFamily()
  local SummaryPresentationFixture = require("tests.support.SummaryPresentationFixture")
  local sourced = SummaryPresentationFixture.manifest()
  local family = manifest()
  family.sprites = assert(sourced.sprites, "the sourced family carries its sprite roles")
  family.transitions = assert(sourced.transitions, "the sourced family carries its transition tracks")
  local visuals = assert(sourced.visuals, "the sourced family carries its visuals")
  for name, record in pairs(visuals) do
    family.visuals[name] = record
  end
  return family, sourced
end

---@param sourced table<string, unknown> generated-shape family
---@param realized table<string, table<string, unknown>> realized images
---@param animation string animation role name
---@return table<string, unknown> realized frame image
local function frameImage(sourced, realized, animation)
  local sprites = assert(sourced.sprites, "the sourced family carries sprite roles")
  local animations = assert(sprites.animations, "sprite roles carry animations")
  local descriptor = assert(animations[animation], "the family carries animation " .. animation)
  local frames = assert(descriptor.frames, "animations carry frames")
  local first = assert(frames[1], "animations carry at least one frame")
  local visual = assert(first.visual, "frames name their visual")
  return assert(realized[visual], "frame visual " .. visual .. " is prepared")
end

---@param family table<string, unknown> grafted test family
---@param record table<string, unknown> display facts
---@param group string native group
---@param pane string "main" or "sub"
---@param extra table<string, unknown>? controller-shaped overrides
---@param extraRealized table<string, table<string, unknown>>? additional prepared images by path
---@return table<string, unknown> recording graphics
---@return table<string, table<string, unknown>> realized images backing the draw
local function drawWithChrome(family, record, group, pane, extra, extraRealized)
  local graphics, textCalls, _, portraits, shader, renderer = composition()
  local realized = realizeVisuals(family)
  if extraRealized ~= nil then
    for key, image in pairs(extraRealized) do
      realized[key] = image
    end
  end
  local status = openStatus(record, group, extra)
  local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realized, {})
  local ok, err = pcall(renderer.drawPane, renderer, status, pane, bundle)
  Assert.isTrue(ok, "dynamic chrome draws through generated roles: " .. tostring(err))
  return graphics, realized
end

-- Type and category icons are sprites drawn at their pinned centers: the
-- mon's types on INFO (one centered, two side by side), one per learned
-- move row, and the selected move's category while its detail is open.
function T.type_and_category_icons_draw_at_their_pinned_centers()
  local family = sourcedFamily()
  local placement = family.sprites.moveIcons
  local icons = MoveIconFixture.manifest()
  local function drawsOf(record, group, extra, visual)
    local graphics = drawWithChrome(family, record, group, "sub", extra)
    local found = {}
    for _, draw in ipairs(graphics.draws) do
      if type(draw.image) == "table" and draw.image.id == "move-icon:" .. visual.image then
        found[#found + 1] = draw
      end
    end
    return found
  end
  local single = drawsOf(facts(), "info", nil, icons.types.grass)
  Assert.equal(#single, 1, "one type draws one icon")
  Assert.equal(single[1].x, placement.infoSingle.x, "a single type centers on its anchor")
  Assert.equal(single[1].y, placement.infoSingle.y, "a single type centers on its anchor")
  local dual = facts()
  dual.identity.types = { "grass", "ghost" }
  local first = drawsOf(dual, "info", nil, icons.types.grass)
  local second = drawsOf(dual, "info", nil, icons.types.ghost)
  Assert.equal(first[1].x, placement.infoPair[1].x, "the first of two types takes the left anchor")
  Assert.equal(second[1].x, placement.infoPair[2].x, "the second of two types takes the right anchor")
  local rows = drawsOf(facts(), "skills", nil, icons.types.normal)
  Assert.equal(#rows, 2, "each learned move draws its type icon")
  Assert.equal(rows[2].y, placement.moveRowBaseY + placement.moveRowStep, "move rows step down their pinned spacing")
  Assert.equal(#drawsOf(facts(), "skills", nil, icons.categories.physical), 0, "category icons wait for the detail")
  local detail = drawsOf(facts(), "skills", { phase = "move_detail", moveSlot = 0 }, icons.categories.physical)
  Assert.equal(detail[1].x, placement.category.x, "the selected move's category draws at its anchor")
  local egg = facts({ isEgg = true })
  Assert.equal(#drawsOf(egg, "info", nil, icons.types.grass), 0, "eggs draw no type icon")
end

-- The open move detail rests with the mon's icon and types and, where
-- reordering is allowed, the Switch tab and its label; sliding shows
-- only the scrolling backing.
function T.open_move_detail_shows_its_mon_tab_and_types()
  local family = sourcedFamily()
  local placement = family.sprites
  local tab = placement.moveDetail.switchTab
  local icons = MoveIconFixture.manifest()
  local dual = facts()
  dual.identity.types = { "grass", "ghost" }
  local function draws(record, extra)
    local status = { phase = "move_detail", moveSlot = 0, allowReorder = true, showMemberCursor = false }
    for key, value in pairs(extra or {}) do
      status[key] = value
    end
    local graphics, realized = drawWithChrome(family, record, "skills", "sub", status)
    local found = { tab = {}, mon = {}, grass = {}, ghost = {}, pressed = {} }
    for _, draw in ipairs(graphics.draws) do
      if draw.image == realized[tab.pressedVisual] then
        found.pressed[#found.pressed + 1] = draw
      elseif draw.image == realized[tab.visual] then
        found.tab[#found.tab + 1] = draw
      elseif type(draw.image) == "table" and draw.image.id == "icon-image" then
        found.mon[#found.mon + 1] = draw
      elseif type(draw.image) == "table" and draw.image.id == "move-icon:" .. icons.types.grass.image then
        found.grass[#found.grass + 1] = draw
      elseif type(draw.image) == "table" and draw.image.id == "move-icon:" .. icons.types.ghost.image then
        found.ghost[#found.ghost + 1] = draw
      end
    end
    return found
  end
  local open = draws(dual)
  Assert.equal(#open.tab, 1, "the Switch tab stamps once")
  Assert.equal(open.tab[1].x, tab.origin.x, "the Switch tab stamps at its origin")
  Assert.equal(open.tab[1].y, tab.origin.y, "the Switch tab stamps at its origin")
  Assert.equal(#open.mon, 1, "the mon's icon draws once")
  Assert.equal(open.mon[1].x, placement.moveDetail.monIcon.x + 16, "the mirrored mon icon centers on its anchor")
  Assert.equal(open.mon[1].sx, -1, "the mon icon faces right")
  Assert.equal(open.grass[1].x, placement.moveIcons.detailTypes[1].x, "the first type takes the first anchor")
  Assert.equal(open.ghost[1].x, placement.moveIcons.detailTypes[2].x, "a second type takes the second anchor")
  local pressedTab = draws(dual, { phase = "move_arming", tabPressed = true })
  Assert.equal(#pressedTab.pressed, 1, "a pressed tab draws its recolored stamp")
  Assert.equal(#pressedTab.tab, 0, "a pressed tab does not also draw the plain stamp")
  Assert.equal(#draws(facts(), { allowReorder = false }).tab, 0, "the tab waits for reordering to be allowed")
  local single = draws(facts())
  Assert.equal(#single.grass, 1, "one type draws one detail icon")
  Assert.equal(#single.ghost, 0, "a single type draws no second icon")
  local reordering = draws(dual, { phase = "move_reorder", reorderSource = 0 })
  Assert.equal(#reordering.tab, 0, "the tab vanishes while a move is held")
  Assert.equal(#reordering.mon, 1, "the mon icon stays while a move is held")
  local sliding = draws(dual, { phase = "move_opening", slide = { kind = "moveDetail", offset = 64 } })
  Assert.equal(#sliding.tab + #sliding.mon, 0, "the tab and icon wait for the panel to rest")
end

-- The ribbons tab stays on the sub backdrops even while the mon has no
-- performance rows, because the page behind it is still reachable.
function T.sub_backdrops_keep_the_ribbons_tab_without_performance()
  local family = sourcedFamily()
  for group, map in pairs({ info = 2, skills = 5 }) do
    local graphics, realized = drawWithChrome(family, facts(), group, "sub")
    local hits = 0
    for _, draw in ipairs(graphics.draws) do
      if draw.image == realized["backdrop" .. map] then
        hits = hits + 1
      end
    end
    Assert.equal(hits, 1, "the " .. group .. " sub pane draws its normal backdrop")
  end
end

-- The forget-move picker uses the restricted sub art and suppresses the
-- party roster, the battle-moves tab, and the Switch tab (the source never
-- calls DrawSwitchButton or copies window 4 in POKEMON_SUMMARY_MODE_FORGET_MOVE).
function T.move_pick_uses_the_restricted_sub_chrome_without_roster_or_tabs()
  local graphics, textCalls, _, portraits, shader, renderer = composition()
  local family = sourcedFamily()
  local realized = realizeVisuals(family)
  local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realized, {})
  local record = facts()
  record.prospectiveMove = {
    kind = "move",
    moveSlot = 4,
    key = "SYN-NEWLEAF",
    name = "SYN-NEWLEAF",
    type = "grass",
    category = "physical",
    powerText = "55",
    accuracyText = "95",
    description = "SYN-NEW-DESC",
    pp = 25,
    ppMax = 25,
    ppUps = 0,
  }
  local status = openStatus(record, "skills", {
    mode = "move_pick",
    phase = "root",
    moveSlot = 0,
    showMemberCursor = true,
    allowReorder = true,
  })
  renderer:drawPane(status, "sub", bundle)
  local restrictedHits, normalHits, memberIcons = 0, 0, 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == realized["backdrop6"] then
      restrictedHits = restrictedHits + 1
    elseif draw.image == realized["backdrop5"] then
      normalHits = normalHits + 1
    elseif type(draw.image) == "table" and draw.image.id == "icon-image" then
      memberIcons = memberIcons + 1
    end
  end
  Assert.equal(restrictedHits, 1, "the picker draws the restricted forget-move backdrop")
  Assert.equal(normalHits, 0, "the picker never draws the normal sub backdrop")
  Assert.equal(memberIcons, 1, "only the move-detail subject icon draws, never the party roster")
  local labels = assert(assert(family.text, "the family carries text").labels, "text carries labels")
  local tab = assert(family.sprites.moveDetail.switchTab, "sprites carry the Switch tab")
  local tabHits = 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == realized[tab.visual] or draw.image == realized[tab.pressedVisual] then
      tabHits = tabHits + 1
    end
  end
  Assert.equal(tabHits, 0, "the picker never draws the Switch tab stamp")
  for _, call in ipairs(textCalls) do
    if call.value ~= nil then
      Assert.isTrue(call.value ~= labels.battleMoves, "the picker prints no battle-moves tab label")
      Assert.isTrue(call.value ~= labels.switchMoveButton, "the picker prints no Switch label")
    end
  end
end

-- The mon's ball draws centered on its pinned anchor on the main pane;
-- a ball without a source sprite draws nothing.
function T.ball_icon_draws_at_its_pinned_center()
  local family = sourcedFamily()
  local placement = family.sprites.ballIcons
  local visual = family.visuals[placement.icons["SYN-BALL"]]
  local function ballDraws(record)
    local graphics = drawWithChrome(family, record, "info", "main")
    local found = {}
    for _, draw in ipairs(graphics.draws) do
      if type(draw.image) == "table" and draw.image.id == "visual:" .. placement.icons["SYN-BALL"] then
        found[#found + 1] = draw
      end
    end
    return found
  end
  local draws = ballDraws(facts())
  Assert.equal(#draws, 1, "the mon's ball draws once")
  Assert.equal(draws[1].x, placement.center.x + visual.offset.x, "the ball centers horizontally on its anchor")
  Assert.equal(draws[1].y, placement.center.y + visual.offset.y, "the ball centers vertically on its anchor")
  local park = facts()
  park.info.ball = "SYN-PARK"
  Assert.equal(#ballDraws(park), 0, "a ball without a source sprite draws nothing")
end

-- Each marking draws its set shape when the mon carries it and its unset
-- shape otherwise, centered on its pinned anchor.
function T.markings_draw_their_set_or_unset_shape()
  local family = sourcedFamily()
  local placement = family.sprites.markings
  local record = facts()
  record.indicators.markings = { true, false, false, false, false, true }
  local graphics = drawWithChrome(family, record, "info", "main")
  local function drawOf(name)
    for _, draw in ipairs(graphics.draws) do
      if type(draw.image) == "table" and draw.image.id == "visual:" .. name then
        return draw
      end
    end
  end
  for index, marking in ipairs(placement) do
    local want = (index == 1 or index == 6) and marking.set or marking.unset
    local other = (index == 1 or index == 6) and marking.unset or marking.set
    local draw = drawOf(want)
    Assert.notNil(draw, "marking " .. index .. " draws its " .. want .. " shape")
    Assert.equal(draw.x, marking.center.x - 4, "marking " .. index .. " centers horizontally")
    Assert.equal(draw.y, marking.center.y - 4, "marking " .. index .. " centers vertically")
    Assert.isNil(drawOf(other), "marking " .. index .. " draws only one state")
  end
end

-- The roster's icons fill their member boxes, centered on the pinned
-- anchors, on every group; detached subjects show no roster.
function T.roster_icons_center_on_their_member_anchors()
  local family = sourcedFamily()
  local anchors = family.sprites.primaryCursor.iconAnchors
  local roster = {}
  for slot = 0, 1 do
    roster[#roster + 1] = { slot = slot, isEgg = false, iconKey = "SYNM/f0", portraitSelector = "SYNM/f0/male/plain" }
  end
  local record = facts({ roster = roster, slotCount = 2, slot = 0 })
  local function icons(group, extra)
    local graphics = drawWithChrome(family, record, group, "sub", extra)
    local found = {}
    for _, draw in ipairs(graphics.draws) do
      if type(draw.image) == "table" and draw.image.id == "icon-image" then
        found[#found + 1] = draw
      end
    end
    return found
  end
  for _, group in ipairs({ "info", "skills", "performance" }) do
    local drawn = icons(group)
    Assert.equal(#drawn, 2, "the " .. group .. " group draws one icon per roster member")
    Assert.equal(drawn[2].x, anchors[2].x - 16, "icons center horizontally on their anchor")
    Assert.equal(drawn[2].y, anchors[2].y - 16, "icons center vertically on their anchor")
  end
  Assert.equal(#icons("info", { showMemberCursor = false }), 0, "detached subjects show no roster icons")
end

function T.member_focus_follows_the_generated_party_anchors()
  local family, sourced = sourcedFamily()
  local cursors =
    assert(assert(family.sprites, "the family carries sprite roles").primaryCursor, "roles carry the primary cursor")
  local anchors = assert(cursors.anchors, "the primary cursor carries its member anchors")
  local focusAnimation = assert(cursors.rootFocus, "the cursor names its root animation")
  local roster = {}
  for slot = 0, 1 do
    roster[#roster + 1] = {
      slot = slot,
      isEgg = false,
      iconKey = "SYNM/f0",
      portraitSelector = "SYNM/f0/male/plain",
    }
  end
  local record = facts({ roster = roster, slotCount = 2, slot = 0 })
  local function cursorAt(slot, mode, group)
    record.slot = slot
    local graphics, realized =
      drawWithChrome(family, record, group or "info", "sub", { slot = slot, spriteTick = 5, mode = mode or "summary" })
    local cursorImage = frameImage(sourced, realized, focusAnimation)
    local found = {}
    for _, draw in ipairs(graphics.draws) do
      if draw.image == cursorImage then
        found[#found + 1] = draw
      end
    end
    return found
  end
  local first = cursorAt(0)
  Assert.equal(#first, 1, "one member cursor draws for the displayed member")
  Assert.equal(first[1].x, anchors[1].x, "the cursor uses its generated anchor")
  Assert.equal(first[1].y, anchors[1].y, "the cursor uses its generated anchor")
  local second = cursorAt(1)
  Assert.equal(#second, 1, "one member cursor draws after switching members")
  Assert.equal(second[1].x, anchors[2].x, "the cursor follows the displayed member")
  Assert.equal(second[1].y, anchors[2].y, "the cursor follows the displayed member")
  Assert.equal(#cursorAt(0, "move_pick"), 0, "the restricted picker hides the member cursor")
  for _, group in ipairs({ "skills", "performance" }) do
    local other = cursorAt(1, nil, group)
    Assert.equal(#other, 1, "the root member cursor stays on the " .. group .. " group")
    Assert.equal(other[1].x, anchors[2].x, "the " .. group .. " cursor keeps its generated anchor")
  end
end

function T.selections_past_party_range_draw_no_member_cursor()
  local family, sourced = sourcedFamily()
  local cursors =
    assert(assert(family.sprites, "the family carries sprite roles").primaryCursor, "roles carry the primary cursor")
  local focusAnimation = assert(cursors.rootFocus, "the cursor names its root animation")
  local roster = {}
  for slot = 0, 6 do
    roster[#roster + 1] = {
      slot = slot,
      isEgg = false,
      iconKey = "SYNM/f0",
      portraitSelector = "SYNM/f0/male/plain",
    }
  end
  local record = facts({ roster = roster, slotCount = 7, slot = 6 })
  local graphics, textCalls, _, portraits, shader, renderer = composition()
  local realized = realizeVisuals(family)
  local status = openStatus(record, "info", { slot = 6, spriteTick = 5, showMemberCursor = false })
  local bundle = readyBundle(family, textDouble(textCalls), portraits, shader, realized, {})
  local ok, err = pcall(renderer.drawPane, renderer, status, "sub", bundle)
  Assert.isTrue(ok, "a selection past party range draws without party member chrome: " .. tostring(err))
  local cursorImage = frameImage(sourced, realized, focusAnimation)
  local found = 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == cursorImage then
      found = found + 1
    end
  end
  Assert.equal(found, 0, "no party member cursor draws without party member chrome")
end

function T.performance_stars_and_modifier_markers_follow_their_facts()
  local family, sourced = sourcedFamily()
  local rows = {
    { stat = "stamina", base = 5, min = 0, max = 3, stars = 2, tone = "below", modifier = 0 },
    { stat = "power", base = 5, min = 0, max = 10, stars = 5, tone = "base", modifier = 0 },
    { stat = "speed", base = 5, min = 0, max = 10, stars = 7, tone = "above", modifier = 2 },
    { stat = "skill", base = 5, min = 0, max = 10, stars = 3, tone = "below", modifier = -1 },
    { stat = "jump", base = 5, min = 0, max = 10, stars = 0, tone = "below", modifier = 0 },
  }
  local record = facts({ performance = rows })
  local graphics, realized = drawWithChrome(family, record, "performance", "main", { spriteTick = 5 })
  local sprows =
    assert(assert(family.sprites, "the family carries sprite roles").performance, "roles carry performance rows").rows
  local toneKey = { base = "starBase", above = "starAbove", below = "starBelow" }
  local expected = {}
  for index, row in ipairs(rows) do
    local sprow = assert(sprows[index], "the family carries performance row " .. index)
    local starAnchors = assert(sprow.stars, "performance rows carry star anchors")
    for i = 0, 4 do
      local anchor = assert(starAnchors[i + 1], "star positions carry anchors")
      if i > row.max then
        -- positions past the row maximum draw nothing.
      elseif i > row.stars then
        expected[#expected + 1] = {
          image = frameImage(sourced, realized, assert(sprow.starEmpty, "rows carry their empty state")),
          x = anchor.x,
          y = anchor.y,
          what = row.stat .. " empty " .. i,
        }
      else
        local key = assert(toneKey[row.tone], "tones select their star state")
        expected[#expected + 1] = {
          image = frameImage(sourced, realized, assert(sprow[key], "rows carry their filled states")),
          x = anchor.x,
          y = anchor.y,
          what = row.stat .. " filled " .. i,
        }
      end
    end
    local modifierAnchor = assert(sprow.modifier, "performance rows carry modifier anchors")
    if row.modifier > 0 then
      expected[#expected + 1] = {
        image = frameImage(sourced, realized, assert(sprow.modifierPositive, "rows carry positive markers")),
        x = modifierAnchor.x,
        y = modifierAnchor.y,
        what = row.stat .. " positive",
      }
    elseif row.modifier < 0 then
      expected[#expected + 1] = {
        image = frameImage(sourced, realized, assert(sprow.modifierNegative, "rows carry negative markers")),
        x = modifierAnchor.x,
        y = modifierAnchor.y,
        what = row.stat .. " negative",
      }
    end
  end
  Assert.isTrue(#expected > 0, "the exercised facts expect star draws")
  for _, want in ipairs(expected) do
    local count = 0
    for _, draw in ipairs(graphics.draws) do
      if draw.image == want.image and draw.x == want.x and draw.y == want.y then
        count = count + 1
      end
    end
    Assert.equal(count, 1, want.what .. " draws exactly once at its generated anchor")
  end
  local wanted = {}
  for _, want in ipairs(expected) do
    wanted[want.image] = wanted[want.image] or {}
    wanted[want.image][want.x .. "," .. want.y] = true
  end
  for _, draw in ipairs(graphics.draws) do
    local positions = wanted[draw.image]
    if positions ~= nil then
      Assert.isTrue(positions[draw.x .. "," .. draw.y] == true, "every star draw lands on a generated anchor")
    end
  end
end

function T.shiny_leaves_and_crown_render_on_the_info_main_pane_only()
  local family, sourced = sourcedFamily()
  local leafRoles = assert(assert(family.sprites, "the family carries sprite roles").leaves, "roles carry leaves")
  local leafAnchors = assert(leafRoles.anchors, "leaves carry their anchors")
  local crownAnchor = assert(leafRoles.crownAnchor, "leaves carry the crown anchor")
  local function indicatorsWith(crown, slots)
    return {
      status = "ok",
      pokerus = "none",
      markings = { false, false, false, false, false, false },
      leaves = slots,
      crown = crown,
      shiny = false,
    }
  end
  local function chromeDraws(record, group, pane)
    local graphics, realized = drawWithChrome(family, record, group, pane, { spriteTick = 5 })
    local leafImage = frameImage(sourced, realized, assert(leafRoles.leaf, "leaves name their animation"))
    local crownImage = frameImage(sourced, realized, assert(leafRoles.crown, "leaves name the crown"))
    local found = {}
    for _, draw in ipairs(graphics.draws) do
      if draw.image == leafImage or draw.image == crownImage then
        found[#found + 1] = draw
      end
    end
    return found, leafImage, crownImage
  end
  local leafy = facts({ indicators = indicatorsWith(false, { true, false, true, false, false }) })
  local leafDraws, leafImage = chromeDraws(leafy, "info", "main")
  Assert.equal(#leafDraws, 2, "each true leaf draws once")
  local positions = {}
  for _, draw in ipairs(leafDraws) do
    Assert.equal(draw.image, leafImage, "leaf slots use the leaf animation")
    positions[draw.x .. "," .. draw.y] = true
  end
  Assert.isTrue(
    positions[leafAnchors[1].x .. "," .. leafAnchors[1].y] == true,
    "the first true leaf uses its generated anchor"
  )
  Assert.isTrue(
    positions[leafAnchors[3].x .. "," .. leafAnchors[3].y] == true,
    "the second true leaf uses its generated anchor"
  )
  local crowned = facts({ indicators = indicatorsWith(true, { true, false, false, false, false }) })
  local crownDraws, _, crownImage = chromeDraws(crowned, "info", "main")
  Assert.equal(#crownDraws, 1, "the crown draws alone")
  Assert.equal(crownDraws[1].image, crownImage, "the crown uses the crown animation")
  Assert.equal(crownDraws[1].x, crownAnchor.x, "the crown uses its generated anchor")
  Assert.equal(crownDraws[1].y, crownAnchor.y, "the crown uses its generated anchor")
  Assert.equal(#chromeDraws(leafy, "skills", "main"), 0, "leaves never leave the info pane")
  Assert.equal(#chromeDraws(leafy, "info", "sub"), 0, "leaves never move to the sub pane")
end

function T.move_reorder_and_ribbon_controls_follow_native_geometry()
  local family, sourced = sourcedFamily()
  local sprites = assert(family.sprites, "the family carries sprite roles")
  local secondary = assert(sprites.secondaryMoveCursor, "roles carry nested move geometry")
  local rowBaseY = assert(secondary.rowBaseY, "move geometry carries its first row")
  local rowStep = assert(secondary.rowStep, "move geometry carries its row step")
  local record = facts()
  local reorder, realized = drawWithChrome(family, record, "skills", "sub", {
    phase = "move_reorder",
    moveSlot = 2,
    reorderSource = 0,
    spriteTick = 5,
  })
  local chromeSet = {}
  for name in pairs(assert(sourced.visuals, "the sourced family carries its visuals")) do
    if name ~= "detailBacking" then
      chromeSet[assert(realized[name], "chrome visual " .. name .. " is prepared")] = true
    end
  end
  local rowSet = {}
  for row = 0, 3 do
    rowSet[rowBaseY + row * rowStep] = true
  end
  local rowHits = {}
  for _, draw in ipairs(reorder.draws) do
    if chromeSet[draw.image] and rowSet[draw.y] then
      rowHits[#rowHits + 1] = draw.y
    end
  end
  table.sort(rowHits)
  Assert.deepEqual(
    rowHits,
    { rowBaseY, rowBaseY + 2 * rowStep },
    "source and target cursors occupy generated row anchors"
  )
  local ribbonRoles = assert(sprites.ribbons, "roles carry ribbon controls")
  local origin = assert(ribbonRoles.origin, "ribbon controls carry their grid origin")
  local columnStep = assert(ribbonRoles.columnStep, "ribbon controls carry their column step")
  local ribbonRowStep = assert(ribbonRoles.rowStep, "ribbon controls carry their row step")
  local cursorAnimation = assert(ribbonRoles.cursor, "ribbon controls name their cursor")
  local prevControl = assert(ribbonRoles.pagePrev, "ribbon controls carry the previous control")
  local nextControl = assert(ribbonRoles.pageNext, "ribbon controls carry the next control")
  local earned = earnedRibbons(20)
  local ribbonArt = {}
  for _, ribbon in ipairs(earned) do
    local art = assert(ribbon.art, "ribbons carry art")
    ribbonArt[assert(art.image, "ribbon art carries its image")] = { id = "ribbon:" .. tostring(ribbon.key) }
  end
  local cases = {
    { index = 0, page = 0, prev = false, next = true },
    { index = 10, page = 1, prev = true, next = true },
    { index = 19, page = 2, prev = true, next = false },
  }
  for _, case in ipairs(cases) do
    local ribbonRecord = facts({ ribbons = earned })
    local graphics, realizedRibbons = drawWithChrome(family, ribbonRecord, "performance", "sub", {
      phase = "ribbon_detail",
      ribbonIndex = case.index,
      ribbonPage = case.page,
      spriteTick = 5,
    }, ribbonArt)
    local cell = case.index % 9
    local cursorX = origin.x + (cell % 3) * columnStep
    local cursorY = origin.y + math.floor(cell / 3) * ribbonRowStep
    local cursorImage = frameImage(sourced, realizedRibbons, cursorAnimation)
    local prevAnchor = assert(prevControl.anchor, "page controls carry anchors")
    local nextAnchor = assert(nextControl.anchor, "page controls carry anchors")
    local prevImage =
      frameImage(sourced, realizedRibbons, assert(prevControl.animation, "page controls name animations"))
    local nextImage =
      frameImage(sourced, realizedRibbons, assert(nextControl.animation, "page controls name animations"))
    local cursorHits, prevHits, nextHits = 0, 0, 0
    for _, draw in ipairs(graphics.draws) do
      if draw.image == cursorImage and draw.x == cursorX and draw.y == cursorY then
        cursorHits = cursorHits + 1
      end
      if draw.image == prevImage and draw.x == prevAnchor.x and draw.y == prevAnchor.y then
        prevHits = prevHits + 1
      end
      if draw.image == nextImage and draw.x == nextAnchor.x and draw.y == nextAnchor.y then
        nextHits = nextHits + 1
      end
    end
    Assert.equal(cursorHits, 1, "the ribbon cursor marks earned ribbon " .. case.index)
    Assert.equal(prevHits > 0, case.prev, "the previous control shows only past the first page")
    Assert.equal(nextHits > 0, case.next, "the next control shows only before the last page")
  end
end

function T.move_detail_backing_follows_the_generated_x_offsets()
  local family, sourced = sourcedFamily()
  local track = assert(
    assert(sourced.transitions, "the sourced family carries transition tracks").moveDetail,
    "tracks carry the move detail"
  )
  Assert.equal(track.axis, "x", "the move track runs along x")
  local positions = assert(track.positions, "tracks carry positions")
  local terminal = positions[#positions]
  local record = facts()
  local cases = {
    {
      phase = "move_opening",
      slide = { kind = "moveDetail", direction = "open", axis = "x", offset = positions[1] },
      x = positions[1],
    },
    {
      phase = "move_opening",
      slide = { kind = "moveDetail", direction = "open", axis = "x", offset = positions[2] },
      x = positions[2],
    },
    { phase = "move_detail", slide = nil, x = terminal },
    {
      phase = "move_closing",
      slide = { kind = "moveDetail", direction = "close", axis = "x", offset = positions[2] },
      x = positions[2],
    },
  }
  for _, case in ipairs(cases) do
    local graphics, realized = drawWithChrome(family, record, "skills", "sub", {
      phase = case.phase,
      moveSlot = 0,
      spriteTick = 5,
      slide = case.slide,
    })
    local backing = assert(realized["detailBacking"], "the detail backing is prepared")
    local hits = 0
    for _, draw in ipairs(graphics.draws) do
      if draw.image == backing then
        hits = hits + 1
        Assert.equal(draw.x, -case.x, "the detail backing scrolls along x by the generated offset")
      end
    end
    Assert.equal(hits, 1, "the detail backing draws exactly once")
  end
end

function T.ribbon_detail_backing_follows_the_generated_y_offsets()
  local family, sourced = sourcedFamily()
  local track = assert(
    assert(sourced.transitions, "the sourced family carries transition tracks").ribbonDetail,
    "tracks carry the ribbon detail"
  )
  Assert.equal(track.axis, "y", "the ribbon track runs along y")
  local positions = assert(track.positions, "tracks carry positions")
  local terminal = positions[#positions]
  local earned = earnedRibbons(3)
  local ribbonArt = {}
  for _, ribbon in ipairs(earned) do
    local art = assert(ribbon.art, "ribbons carry art")
    ribbonArt[assert(art.image, "ribbon art carries its image")] = { id = "ribbon:" .. tostring(ribbon.key) }
  end
  local record = facts({ ribbons = earned })
  local cases = {
    {
      phase = "ribbon_opening",
      slide = { kind = "ribbonDetail", direction = "open", axis = "y", offset = positions[1] },
      y = positions[1],
    },
    {
      phase = "ribbon_opening",
      slide = { kind = "ribbonDetail", direction = "open", axis = "y", offset = positions[2] },
      y = positions[2],
    },
    { phase = "ribbon_detail", slide = nil, y = terminal },
    {
      phase = "ribbon_closing",
      slide = { kind = "ribbonDetail", direction = "close", axis = "y", offset = positions[2] },
      y = positions[2],
    },
  }
  for _, case in ipairs(cases) do
    local graphics, realized = drawWithChrome(family, record, "performance", "sub", {
      phase = case.phase,
      ribbonIndex = 0,
      ribbonPage = 0,
      spriteTick = 5,
      slide = case.slide,
    }, ribbonArt)
    local backing = assert(realized["detailBacking"], "the detail backing is prepared")
    local hits = 0
    for _, draw in ipairs(graphics.draws) do
      if draw.image == backing then
        hits = hits + 1
        Assert.equal(draw.y, -case.y, "the detail backing scrolls along y by the generated offset")
      end
    end
    Assert.equal(hits, 1, "the detail backing draws exactly once")
  end
end

function T.sampled_frames_hold_prefix_and_loop_origins_with_visual_offsets()
  local family = sourcedFamily()
  local sprites = assert(family.sprites, "the family carries sprite roles")
  local animations = assert(sprites.animations, "sprite roles carry animations")
  animations.looped = {
    frames = {
      { visual = "syn-rootFocus", durationTicks = 2 },
      { visual = "syn-moveRowFocus", durationTicks = 1 },
      { visual = "syn-restrictedCancel", durationTicks = 1 },
    },
    loopFrom = 2,
    playback = "loop",
  }
  animations.single = {
    frames = {
      { visual = "syn-rootFocus", durationTicks = 1 },
      { visual = "syn-moveRowFocus", durationTicks = 1 },
    },
    loopFrom = 1,
    playback = "once",
  }
  family.visuals["syn-moveRowFocus"].offset = { x = 3, y = -2 }
  local cursors = assert(sprites.primaryCursor, "roles carry the primary cursor")
  local anchor = assert(assert(cursors.anchors, "the cursor carries anchors")[1], "the cursor covers slot 0")
  local record = facts()
  local function cursorAt(animation, tick)
    cursors.rootFocus = animation
    local graphics, realized = drawWithChrome(family, record, "info", "sub", { slot = 0, spriteTick = tick })
    local first = assert(realized["syn-rootFocus"], "the first frame visual is prepared")
    local second = assert(realized["syn-moveRowFocus"], "the second frame visual is prepared")
    local third = assert(realized["syn-restrictedCancel"], "the third frame visual is prepared")
    local found = {}
    for _, draw in ipairs(graphics.draws) do
      if draw.image == first or draw.image == second or draw.image == third then
        found[#found + 1] = draw
      end
    end
    Assert.equal(#found, 1, "one cursor frame draws at tick " .. tick)
    return found[1], first, second, third
  end
  local loopedFrames = { "first", "first", "second", "third", "second", "third" }
  for tick = 0, 5 do
    local draw, first, second, third = cursorAt("looped", tick)
    local want = loopedFrames[tick + 1]
    if want == "first" then
      Assert.equal(draw.image, first, "the looped prefix holds tick " .. tick)
      Assert.equal(draw.x, anchor.x, "unoffset frames keep their anchor at tick " .. tick)
      Assert.equal(draw.y, anchor.y, "unoffset frames keep their anchor at tick " .. tick)
    elseif want == "second" then
      Assert.equal(draw.image, second, "the looped cycle reaches its origin at tick " .. tick)
      Assert.equal(draw.x, anchor.x + 3, "frame visuals apply their compiled x offset")
      Assert.equal(draw.y, anchor.y - 2, "frame visuals apply their compiled y offset")
    else
      Assert.equal(draw.image, third, "the looped cycle advances past its origin at tick " .. tick)
      Assert.equal(draw.x, anchor.x, "unoffset frames keep their anchor at tick " .. tick)
      Assert.equal(draw.y, anchor.y, "unoffset frames keep their anchor at tick " .. tick)
    end
  end
  for _, tick in ipairs({ 0, 1, 9 }) do
    local draw, first, second = cursorAt("single", tick)
    if tick == 0 then
      Assert.equal(draw.image, first, "one-shot playback starts on its first frame")
    else
      Assert.equal(draw.image, second, "one-shot playback rests on its final frame")
    end
  end
  cursors.rootFocus = "leaf"
  local heldGraphics, heldRealized = drawWithChrome(family, record, "info", "sub", { slot = 0, spriteTick = 50 })
  local leafImage = assert(heldRealized["syn-leaf"], "the leaf frame visual is prepared")
  local leafHits = 0
  for _, draw in ipairs(heldGraphics.draws) do
    if draw.image == leafImage then
      leafHits = leafHits + 1
      Assert.equal(draw.x, anchor.x, "single-frame playbacks hold their anchor")
      Assert.equal(draw.y, anchor.y, "single-frame playbacks hold their anchor")
    end
  end
  Assert.equal(leafHits, 1, "single-frame playbacks draw once at any tick")
end

function T.performance_pane_never_fabricates_sheen_sparkles()
  local family = manifest()
  local record = facts({ performance = performanceRows(), contest = { sheen = 255, sheenSparkles = 12 } })
  local graphics = drawWithChrome(family, record, "performance", "main", { spriteTick = 0 })
  for _, rectangle in ipairs(graphics.rectangles) do
    Assert.isTrue(
      rectangle.w == SummaryRenderer.PANE_WIDTH and rectangle.h == SummaryRenderer.PANE_HEIGHT,
      "the performance pane draws no fabricated sparkle rectangles"
    )
  end
end

return { tests = T }
