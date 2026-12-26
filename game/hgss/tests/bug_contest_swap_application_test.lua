-- The retail catch comparison application: first-catch acknowledgment,
-- the two-mon choice with its integer scroll, source messages and
-- six-unit fades, panel facts taken from the real mon derivation, and
-- the per-open lease lifetime. The screen is driven only through its
-- public input/update/status surface over a scripted preparation lease
-- carrying a synthetic semantic manifest; no draw call is attempted and
-- the host graphics namespace is trapped for allocations throughout.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local Personality = require("libs.mons.src.gen4.Personality")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local SourceTick = require("libs.hgss.src.field.SourceTick")

local T = {
  metadata = {
    tags = { "bug_contest_swap" },
  },
  tests = {},
}

local loaded = {}

-- Loads an application leaf that does not exist yet at this baseline.
-- The failure names the missing behavior instead of surfacing as a
-- suite load error, so the pre-implementation red stays attributable.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  if loaded[moduleName] ~= nil then
    return loaded[moduleName]
  end
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage .. ": " .. tostring(mod), 0)
  end
  assert(type(mod) == "table", missingMessage)
  loaded[moduleName] = mod --[[@as table]]
  return mod --[[@as table]]
end

local function screenModule()
  return requireFeature(
    "game.hgss.src.bugcontest.BugContestSwapScreenState",
    "the catch comparison screen does not exist yet: no first-catch acknowledgement or two-mon choice can run"
  )
end

---@param value unknown
---@return unknown
local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = deepCopy(item)
  end
  return out
end

local ASSET_DIR = "assets/generated/bug-contest-swap"

---@param pathIndex integer
---@param width integer
---@param height integer
---@return table image record
local function imageRecord(pathIndex, width, height)
  return {
    path = ASSET_DIR .. "/image-" .. pathIndex .. ".g4im",
    width = width,
    height = height,
    origin = { x = 0, y = 0 },
  }
end

---@param pathIndex integer
---@return table animation sequence
local function sequenceRecord(pathIndex)
  return {
    playMode = "forward_loop",
    loopStartFrameIdx = 0,
    frames = {
      {
        path = ASSET_DIR .. "/anim-" .. pathIndex .. "-0.g4im",
        width = 96,
        height = 64,
        origin = { x = -48, y = -32 },
        duration = 4,
      },
      {
        path = ASSET_DIR .. "/anim-" .. pathIndex .. "-1.g4im",
        width = 96,
        height = 64,
        origin = { x = -48, y = -32 },
        duration = 8,
      },
      {
        path = ASSET_DIR .. "/anim-" .. pathIndex .. "-2.g4im",
        width = 96,
        height = 64,
        origin = { x = -48, y = -32 },
        duration = 8,
      },
    },
  }
end

---@return table manifest
local function syntheticManifest()
  local function glyphs(text)
    local tokens = {}
    for index = 1, #text do
      tokens[#tokens + 1] = { kind = "glyph", code = text:byte(index), text = text:sub(index, index) }
    end
    tokens[#tokens + 1] = { kind = "eos" }
    return tokens
  end
  local messages = {
    [0] = glyphs("You caught a contest mon!"),
    [1] = glyphs("Keep the new catch instead?"),
    [2] = glyphs("The new catch is kept."),
    [3] = glyphs("The earlier catch is kept."),
    [4] = glyphs("Species"),
    [5] = glyphs("Male marker"),
    [6] = glyphs("Female marker"),
    [7] = glyphs("Genderless marker"),
  }
  local hpBar = {}
  for _, role in ipairs({ "green", "yellow", "red" }) do
    local tiles = {}
    for fill = 0, 8 do
      tiles[fill] = {
        path = ASSET_DIR .. "/hp-" .. role .. "-" .. fill .. ".g4im",
        width = 8,
        height = 8,
        origin = { x = 0, y = 0 },
      }
    end
    hpBar[role] = { tiles = tiles }
  end
  local function glyphRecord(stem, width)
    return { path = ASSET_DIR .. "/" .. stem .. ".g4im", width = width, height = 8, origin = { x = 0, y = 0 } }
  end
  local digits = {}
  for digit = 0, 9 do
    digits[digit + 1] = glyphRecord("digit-" .. digit, 8)
  end
  local numberGlyphs = {
    advance = 8,
    height = 8,
    digits = digits,
    slash = glyphRecord("slash", 8),
    level = glyphRecord("level", 16),
  }
  local panel = sequenceRecord(1)
  panel.frames = { panel.frames[1] }
  local cursor = sequenceRecord(2)
  local ink = { r = 1, g = 2, b = 3 }
  return {
    schema = "g4-bug-contest-swap-v3",
    versionId = "heartgold",
    screens = { main = imageRecord(1, 256, 192), sub = imageRecord(2, 256, 192) },
    backgrounds = { main = imageRecord(1, 256, 192), sub = imageRecord(2, 256, 192) },
    panel = panel,
    cursor = cursor,
    animations = { panel = panel, cursor = cursor },
    hpBar = hpBar,
    hpTiles = hpBar,
    numberGlyphs = numberGlyphs,
    messages = messages,
    palette = {
      main = { foreground = ink, shadow = ink, background = ink },
      panel = { foreground = ink, shadow = ink, background = ink },
    },
    audio = { sequences = { "SEQ_SE_DP_SELECT", "SEQ_SE_DP_BUTTON9" } },
  }
end

-- A scripted preparation lease: each prepare consumes the next step
-- ("pending", "ready", or "failed"), ready commits a whole bundle over
-- the synthetic manifest, and releases count exactly once.
---@param script string[]
---@param manifest table
---@return table lease
local function scriptedLease(script, manifest)
  local calls, releases = 0, 0
  local lease = {}
  function lease:prepare()
    calls = calls + 1
    local stepName = script[math.min(calls, #script)]
    if stepName == "failed" then
      return { kind = "failed", error = "fixture preparation failure" }
    end
    if stepName == "ready" then
      -- The production committed-bundle shape: manifest plus prepared
      -- visuals (empty here because this suite never paints), the
      -- prompt, and the borrowed text/window services.
      local assets = {
        manifest = manifest,
        preparedVisuals = {},
        prompt = { draw = function() end, release = function() end },
        text0 = {},
        text1 = {},
        window = {},
      }
      return { kind = "ready", assets = assets }
    end
    return { kind = "pending" }
  end
  function lease:release()
    releases = releases + 1
    return nil
  end
  lease._releases = function()
    return releases
  end
  return lease
end

---@param name string
---@return table measurement
local function dualMeasurement(name)
  local topology = ScreenTopology.dualDisplay(
    { id = "world", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
    { id = "aux", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
  )
  return { width = 512, height = 384, topology = topology, pixelRatio = 1, signature = name }
end

---@return table service, table factory, table catalog
local function makeMonService()
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xB1601002):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xB1601003, catalog)
  return service, factory, catalog
end

-- The pure display derivation the screen borrows, over the real mon
-- service and catalog: species fact (never the nickname), level,
-- current and maximum health, and the personality gender.
---@param service table
---@param catalog table
---@return fun(mon: table): table
local function deriveMonFor(service, catalog)
  return function(mon)
    local derived = service:derive(mon)
    local species = catalog:species(mon.species)
    return {
      species = mon.species,
      speciesName = species.name,
      name = species.name,
      form = mon.form,
      level = derived.level,
      maxHp = derived.maxHp,
      currentHp = mon.condition.currentHp,
      hp = mon.condition.currentHp,
      gender = Personality.gender(species.genderRatio, mon.personality),
      iconKey = mon.species .. "/f" .. tostring(mon.form),
    }
  end
end

-- Builds one real mon record, nudging personality so the derived
-- gender is the requested one, then wounding it to the requested
-- fraction of its derived maximum health.
---@param factory table
---@param service table
---@param species string
---@param gender string "male"|"female"|"genderless"
---@param hpFraction number 0..1 (1 keeps full health)
---@return table mon
local function makeMon(factory, service, species, gender, hpFraction)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 9 }))
  if gender ~= "genderless" then
    local wantFemale = gender == "female"
    local low = mon.personality % 256
    local isFemale = low < 31
    if wantFemale ~= isFemale then
      mon.personality = mon.personality - low + (wantFemale and 10 or 200)
    end
  end
  mon.nickname = "SPARKY"
  local maxHp = service:derive(mon).maxHp
  local hp = math.floor(maxHp * hpFraction)
  if hpFraction >= 1 then
    hp = maxHp
  elseif hp < 1 then
    hp = 1
  end
  mon.condition.currentHp = math.min(hp, maxHp)
  return mon
end

---@param sessionId string
---@param choiceId string
---@param previous table?
---@param newMon table
---@param sportBalls integer
---@return table request
local function makeRequest(sessionId, choiceId, previous, newMon, sportBalls)
  return {
    sessionId = sessionId,
    choiceId = choiceId,
    previous = previous,
    new = newMon,
    sportBalls = sportBalls,
  }
end

-- One open screen over a scripted lease, stepped only through the
-- public input/updateFixed/status surface. Host graphics allocations
-- are trapped for the whole journey.
---@param opts { request: table, script: string[]? }
---@return table harness
local function openScreen(opts)
  local manifest = syntheticManifest()
  local service, factory, catalog = makeMonService()
  local harness = {
    tick = 0,
    cues = {},
    manifest = manifest,
    measurement = dualMeasurement("swap-test-dual"),
    service = service,
    factory = factory,
    catalog = catalog,
    request = opts.request,
    snapshot = deepCopy(opts.request),
  }
  local function recordCue(sequence)
    harness.cues[#harness.cues + 1] = tostring(sequence)
  end
  harness.recordCue = recordCue
  local audio = setmetatable({}, {
    __index = function()
      return function(first, second)
        recordCue(second or first)
      end
    end,
  })
  harness.audio = audio
  local textFake = setmetatable({}, {
    __index = function()
      return function()
        return true
      end
    end,
  })
  local windowsFake = opts.windows or {
    drawWindow = function() end,
  }
  local iconProvider = setmetatable({
    prepareKeys = function()
      return true
    end,
    isPrepared = function()
      return true
    end,
    dimensions = function()
      return 32, 32
    end,
  }, {
    __index = function()
      return function()
        return { width = 32, height = 32 }
      end
    end,
  })
  harness.lease = scriptedLease(opts.script or { "pending", "ready" }, manifest)
  local Screen = screenModule()
  harness.screen = Screen.new({
    request = opts.request,
    lease = harness.lease,
    monCatalog = catalog,
    deriveMon = deriveMonFor(service, catalog),
    measureDisplay = function()
      return harness.measurement
    end,
    text = textFake,
    text0 = textFake,
    text1 = textFake,
    windows = windowsFake,
    window = windowsFake,
    audio = audio,
    effect = recordCue,
    monIconProvider = iconProvider,
    options = {
      textFrame = 3,
      textSpeed = "mid",
      battleStyle = "shift",
      battleScene = true,
      soundMode = "stereo",
      battleSpeed = 1,
    },
    uiManifest = {},
  })
  harness.graphicsAllocations = 0
  return harness
end

-- Traps host graphics allocation entry points for one step and
-- accumulates the count on the harness.
---@param harness table
---@param fn fun()
local function trappedStep(harness, fn)
  local graphics = love ~= nil and love.graphics or nil
  if graphics == nil then
    fn()
    return
  end
  local names = { "newImage", "newImageData", "newCanvas", "newQuad", "newMesh", "newShader" }
  local originals = {}
  for _, name in ipairs(names) do
    originals[name] = graphics[name]
    if type(originals[name]) == "function" then
      graphics[name] = function(...)
        harness.graphicsAllocations = harness.graphicsAllocations + 1
        return originals[name](...)
      end
    end
  end
  local ok, err = pcall(fn)
  for _, name in ipairs(names) do
    if originals[name] ~= nil then
      graphics[name] = originals[name]
    end
  end
  if not ok then
    error(err, 0)
  end
end

---@param harness table
---@param events table[]?
local function step(harness, events)
  trappedStep(harness, function()
    harness.tick = harness.tick + 1
    if events ~= nil and #events > 0 and type(harness.screen.input) == "function" then
      harness.screen:input(events)
    end
    harness.screen:updateFixed(SourceTick.DT)
  end)
end

---@param harness table
---@return table status
local function statusOf(harness)
  local status = harness.screen:status()
  Assert.isTrue(type(status) == "table" or type(status) == "string", "the screen publishes its status")
  if type(status) == "string" then
    return { phase = status }
  end
  assert(type(status) == "table", "status asserted table above")
  return status
end

---@param harness table
---@return string phase
local function phaseOf(harness)
  local status = statusOf(harness)
  local phase = status.phase or status.status or status.state or status.kind or status.mode
  Assert.isTrue(type(phase) == "string", "the status names its phase")
  assert(type(phase) == "string", "phase asserted above")
  return phase
end

---@param harness table
---@return table view
local function viewOf(harness)
  local status = statusOf(harness)
  if type(status.view) == "table" then
    return status.view
  end
  return status
end

---@param harness table
---@return table? result
local function resultOf(harness)
  local status = statusOf(harness)
  if type(status.result) == "table" then
    return status.result
  end
  if phaseOf(harness) == "complete" and type(harness.screen.takeResult) == "function" then
    local taken = harness.screen.takeResult(harness.screen)
    if type(taken) == "table" then
      return taken
    end
  end
  return nil
end

---@param harness table
---@return unknown error
local function errorOf(harness)
  local status = statusOf(harness)
  return status.error or status.preparationError or status.failCause
end

-- Deep search for the first value stored under any listed key.
---@param root unknown
---@param keys table<string, boolean>
---@return unknown value
local function findKey(root, keys)
  local seen = {}
  local function visit(value, depth)
    if type(value) ~= "table" or depth > 6 or seen[value] then
      return nil
    end
    seen[value] = true
    for key, child in pairs(value) do
      if keys[key] then
        return child
      end
    end
    for _, child in pairs(value) do
      local found = visit(child, depth + 1)
      if found ~= nil then
        return found
      end
    end
    return nil
  end
  return visit(root, 0)
end

---@param harness table
---@return integer?
local function messageIdOf(harness)
  local value = findKey(statusOf(harness), {
    messageId = true,
    currentMessageId = true,
    message = true,
    msgId = true,
  })
  if type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 7 then
    return value
  end
  if type(value) == "table" then
    local id = value.id or value.messageId
    if type(id) == "number" then
      return id
    end
  end
  return nil
end

---@param harness table
---@return boolean
local function printingOf(harness)
  local value = findKey(statusOf(harness), { printerWaiting = true, printing = true, isPrinting = true })
  return value == true
end

---@param value unknown
---@return string? "yes" or "no"
local function normalizeSelection(value)
  if value == "yes" or value == "no" then
    return value
  end
  if value == 0 then
    return "yes"
  end
  if value == 1 then
    return "no"
  end
  if type(value) == "table" then
    return normalizeSelection(value.selected or value.selection or value.cursor or value.cursorPos)
  end
  return nil
end

---@param harness table
---@return string? prompt selection while a prompt is open
local function promptSelectionOf(harness)
  local root = statusOf(harness)
  local prompt = findKey(root, { prompt = true, yesNo = true, yesNoPrompt = true })
  if type(prompt) == "table" then
    if prompt.active == false or prompt.open == false then
      return nil
    end
    return normalizeSelection(prompt.selected or prompt.selection or prompt.cursor or prompt.cursorPos or prompt)
  end
  local view = viewOf(harness)
  if type(view) == "table" and view.prompt == nil and view.yesNo == nil then
    return nil
  end
  return normalizeSelection(findKey(root, { selected = true, selection = true }))
end

---@param harness table
---@return string? prompt selection or nil when no prompt is open
local function promptOpenSelection(harness)
  local prompt = findKey(statusOf(harness), { prompt = true, yesNo = true, yesNoPrompt = true })
  if prompt == nil then
    return nil
  end
  return promptSelectionOf(harness)
end

-- Collects normalized panel facts from every panel-shaped record in
-- the published status: a record carrying a vertical position plus
-- mon display facts somewhere beneath it.
---@param harness table
---@return table[] panels each { y, speciesName, gender, level, currentHp, maxHp, hpFill, hpColor }
local function panelsOf(harness)
  local panels = {}
  local seen = {}
  local function factNumber(node, keys)
    local value = findKey(node, keys)
    if type(value) == "number" then
      return value
    end
    return nil
  end
  local function factString(node, keys)
    local value = findKey(node, keys)
    if type(value) == "string" then
      return value
    end
    return nil
  end
  local function visit(node, depth)
    if type(node) ~= "table" or depth > 6 or seen[node] then
      return
    end
    seen[node] = true
    local y = node.y
    if type(y) ~= "number" and type(node.position) == "table" then
      y = node.position.y
    end
    if type(y) ~= "number" and type(node.rect) == "table" then
      y = node.rect.y
    end
    local currentHp = factNumber(node, { currentHp = true, hp = true, currentHP = true })
    local speciesName = factString(node, { speciesName = true, species = true })
    if type(y) == "number" and currentHp ~= nil then
      local hpNode = node.hpBar or node.hp or node
      panels[#panels + 1] = {
        y = y,
        speciesName = speciesName,
        gender = factString(node, { gender = true }),
        level = factNumber(node, { level = true }),
        currentHp = currentHp,
        maxHp = factNumber(node, { maxHp = true, maxHP = true, maxHealth = true }),
        hpFill = factNumber(
          hpNode,
          { fillPixels = true, hpPixels = true, filledPixels = true, fill = true, length = true }
        ),
        hpColor = factString(hpNode, { hpColor = true, barColor = true, color = true }),
        node = node,
      }
      return
    end
    for _, child in pairs(node) do
      if type(child) == "table" then
        visit(child, depth + 1)
      end
    end
  end
  visit(statusOf(harness), 0)
  return panels
end

---@param harness table
---@param predicate fun(): boolean
---@param budget integer
---@param label string
local function waitUntil(harness, predicate, budget, label)
  for _ = 1, budget do
    if predicate() then
      return
    end
    step(harness, {})
  end
  Assert.isTrue(
    predicate(),
    label .. " (phase=" .. phaseOf(harness) .. ", message=" .. tostring(messageIdOf(harness)) .. ")"
  )
end

---@param harness table
---@param phase string
local function waitPhase(harness, phase)
  waitUntil(harness, function()
    return phaseOf(harness) == phase
  end, 4000, "the screen reaches " .. phase)
end

-- Waits until the printer is done in the phase that shows a message:
-- the phase itself is the observable, printer projection only helps.
---@param harness table
---@param phase string
---@param messageId integer
local function waitPrinted(harness, phase, messageId)
  waitUntil(harness, function()
    return phaseOf(harness) == phase and messageIdOf(harness) == messageId and not printingOf(harness)
  end, 6000, "message " .. messageId .. " finishes printing in " .. phase)
end

---@param harness table
local function confirm(harness)
  step(harness, { { type = "confirm" } })
end

---@param harness table
local function cancel(harness)
  step(harness, { { type = "cancel" } })
end

---@param harness table
---@param direction string
local function navigate(harness, direction)
  step(harness, { { type = "navigate", direction = direction } })
end

---@param harness table
---@return table? plan
local function planOf(harness)
  local screen = harness.screen
  if type(screen.presentationPlan) == "function" then
    local ok, plan = pcall(screen.presentationPlan, screen)
    if ok and type(plan) == "table" then
      return plan
    end
  end
  local status = statusOf(harness)
  if type(status.presentation) == "table" then
    return status.presentation
  end
  if type(status.plan) == "table" then
    return status.plan
  end
  return nil
end

-- Touch coordinates for one native logical point: through the
-- published interactive pane when the plan carries one, otherwise the
-- logical point itself (the single-pane identity host).
---@param harness table
---@param nativeX number
---@param nativeY number
---@return number hostX, number hostY
local function hostPoint(harness, nativeX, nativeY)
  local plan = planOf(harness)
  if plan ~= nil and type(plan.panes) == "table" then
    for index = #plan.panes, 1, -1 do
      local pane = plan.panes[index]
      if pane.interactive == true and type(pane.placement) == "table" then
        return LayoutGeometry.logicalToHost(pane.placement, nativeX, nativeY)
      end
    end
  end
  return nativeX, nativeY
end

---@param harness table
---@param nativeX number
---@param nativeY number
---@param pointerId integer?
local function touch(harness, nativeX, nativeY, pointerId)
  local hostX, hostY = hostPoint(harness, nativeX, nativeY)
  local id = pointerId or 7
  step(harness, { { type = "pointer_down", pointerId = id, x = hostX, y = hostY } })
  step(harness, { { type = "pointer_up", pointerId = id, x = hostX, y = hostY } })
end

-- The prompt rows in native main-screen coordinates: the source
-- prompt origin tile (25,10) at 48x32 per row, Yes above No.
local PROMPT_X, PROMPT_Y, PROMPT_W, PROMPT_H = 200, 80, 48, 32

---@param harness table
---@param row string "yes" or "no"
local function touchPromptRow(harness, row)
  local y = PROMPT_Y + (row == "no" and PROMPT_H or 0) + PROMPT_H / 2
  touch(harness, PROMPT_X + PROMPT_W / 2, y)
end

-- Independent source scroll arithmetic: each accepted tick moves
-- floor(distance/4) with sign, stopping when distance <= 1 or the
-- step is 0 (never snapping to the target).
---@param start integer
---@param target integer
---@return integer finalY, integer[] positions after each step
local function simulateScroll(start, target)
  local positions = {}
  local y = start
  for _ = 1, 200 do
    local distance = math.abs(target - y)
    local advance = math.floor(distance / 4)
    if distance <= 1 or advance == 0 then
      break
    end
    if y > target then
      advance = -advance
    end
    y = y + advance
    positions[#positions + 1] = y
  end
  return y, positions
end

---@param currentHp integer
---@param maxHp integer
---@return integer fillPixels, string colorRole
local function expectedHpBar(currentHp, maxHp)
  local pixels = math.floor(currentHp * 48 / maxHp)
  if pixels == 0 and currentHp > 0 then
    pixels = 1
  end
  local color
  if currentHp == maxHp then
    color = "green"
  elseif pixels * 2 > 48 then
    color = "green"
  elseif pixels * 5 > 48 then
    color = "yellow"
  elseif pixels > 0 then
    color = "red"
  else
    color = "green"
  end
  return pixels, color
end

---@param harness table
---@return table<string, table> panels keyed by species name
local function panelsBySpecies(harness)
  local bySpecies = {}
  for _, panel in ipairs(panelsOf(harness)) do
    Assert.isTrue(type(panel.speciesName) == "string", "each panel names its species fact")
    bySpecies[panel.speciesName] = panel
  end
  return bySpecies
end

local function disposeScreen(harness)
  if type(harness.screen.dispose) == "function" then
    harness.screen:dispose()
  end
end

-- A first catch has no previous mon: the entry fade gates input, the
-- caught message prints (B only hurries the printer), a fresh confirm
-- or touch acknowledges, and the stamped keep-new result appears only
-- after the exit fade. The request snapshot is never rewritten.
function T.tests.first_catch_acknowledges_only_to_keep_new()
  local service, factory = makeMonService()
  local caught = makeMon(factory, service, "EEVEE", "female", 0.8)
  local request = makeRequest("contest-a", "contest-a:choice:1", nil, caught, 17)
  local harness = openScreen({ request = request })

  -- Entry fade: six native steps, input swallowed throughout.
  local sawEntering = false
  for tick = 1, 10 do
    if phaseOf(harness) == "entering" then
      sawEntering = true
    end
    if tick == 2 then
      confirm(harness)
    else
      step(harness, {})
    end
    Assert.isNil(resultOf(harness), "no result escapes the entry fade")
  end
  Assert.isTrue(sawEntering, "the screen enters through its fade phase")

  waitPrinted(harness, "show_caught", 0)
  Assert.isNil(resultOf(harness), "printing the caught message settles nothing")

  -- Panel facts come from the real derivation: species (not the
  -- SPARKY nickname), female, derived level and wounded health.
  local panels = panelsBySpecies(harness)
  local panel = panels["EEVEE"]
  Assert.notNil(panel, "the caught panel is published")
  assert(panel ~= nil, "panel asserted above")
  Assert.equal(panel.y, 72, "the single panel rests at the source center")
  Assert.equal(panel.gender, "female", "the panel shows the derived gender")
  local expectedMax = service:derive(caught).maxHp
  Assert.equal(panel.maxHp, expectedMax, "the panel shows the derived maximum health")
  Assert.equal(panel.currentHp, caught.condition.currentHp, "the panel shows the real wounded health")
  Assert.isTrue(panel.currentHp < expectedMax, "the caught mon is never healed for display")
  local expectedFill, expectedColor = expectedHpBar(panel.currentHp, expectedMax)
  if panel.hpFill ~= nil then
    Assert.equal(panel.hpFill, expectedFill, "the HP fill follows the source pixel arithmetic")
  end
  if panel.hpColor ~= nil then
    Assert.equal(panel.hpColor, expectedColor, "the HP bar takes the source color role")
  end

  -- Held repeat confirmations never acknowledge; only a fresh edge.
  step(harness, { { type = "confirm", ["repeat"] = true } })
  Assert.equal(phaseOf(harness), "show_caught", "a held repeat never acknowledges")

  -- Acknowledgement runs the exit fade; no early result.
  confirm(harness)
  local sawExiting = phaseOf(harness) == "exiting"
  Assert.isNil(resultOf(harness), "the result waits for the exit fade")
  confirm(harness)
  Assert.isNil(resultOf(harness), "input during the exit fade settles nothing")
  waitPhase(harness, "complete")
  if not sawExiting then
    -- The fade may complete inside the acknowledging tick batch on
    -- some clocks; the gated result above is the contract either way.
  end
  local result = resultOf(harness)
  Assert.notNil(result, "the completed screen publishes its result")
  assert(result ~= nil, "result asserted above")
  Assert.equal(result.sessionId, "contest-a", "the result carries the request session")
  Assert.equal(result.choiceId, "contest-a:choice:1", "the result carries the request choice")
  Assert.equal(result.choice, "keep_new", "a first catch can only keep the new mon")

  Assert.deepEqual(request, harness.snapshot, "the screen never rewrites the request snapshot")
  Assert.isTrue(#harness.cues >= 1 and harness.cues[#harness.cues] ~= nil, "the acknowledgement plays its source cue")
  local sawSelect = false
  for _, cue in ipairs(harness.cues) do
    if cue == "SEQ_SE_DP_SELECT" then
      sawSelect = true
    end
  end
  Assert.isTrue(sawSelect, "the acknowledgement cue is the source select sound")

  disposeScreen(harness)
  disposeScreen(harness)
  Assert.equal(harness.lease._releases(), 1, "disposal releases the lease exactly once")
  Assert.equal(harness.graphicsAllocations, 0, "the headless journey never allocates host graphics")
end

-- B during printing only hurries the message; it never dismisses the
-- first-catch acknowledgement, and touch acknowledges exactly like a
-- fresh confirm once printing has settled.
function T.tests.cancel_only_hurries_printing_and_touch_acknowledges()
  local service, factory = makeMonService()
  local caught = makeMon(factory, service, "CHIKORITA", "male", 1)
  local request = makeRequest("contest-b", "contest-b:choice:1", nil, caught, 19)
  local harness = openScreen({ request = request })
  waitUntil(harness, function()
    return phaseOf(harness) == "show_caught" and messageIdOf(harness) == 0
  end, 4000, "the caught message starts printing")
  cancel(harness)
  Assert.equal(phaseOf(harness), "show_caught", "cancel during printing never dismisses the acknowledgement")
  Assert.isNil(resultOf(harness), "cancel during printing settles nothing")
  waitPrinted(harness, "show_caught", 0)
  touch(harness, 128, 96)
  waitPhase(harness, "complete")
  local result = assert(resultOf(harness), "touch acknowledgement completes the screen")
  Assert.equal(result.choice, "keep_new", "touch keeps the first catch")
  disposeScreen(harness)
  Assert.equal(harness.lease._releases(), 1, "the lease releases exactly once")
  Assert.equal(harness.graphicsAllocations, 0, "the headless journey never allocates host graphics")
end

-- Drives a two-mon screen to its open prompt and returns the harness
-- with the prompt selection asserted back at Yes.
---@param harness table
local function reachPrompt(harness)
  waitPrinted(harness, "choose", 1)
  waitUntil(harness, function()
    return promptOpenSelection(harness) ~= nil
  end, 6000, "the yes/no prompt opens after the choose message")
  Assert.equal(promptOpenSelection(harness), "yes", "the prompt starts on Yes")
  local panels = panelsBySpecies(harness)
  Assert.equal(panels["CHIKORITA"].y, 32, "the new panel starts at the source upper position")
  Assert.equal(panels["SHEDINJA"].y, 112, "the previous panel starts at the source lower position")
  Assert.equal(panels["SHEDINJA"].gender, "genderless", "the previous panel derives genderless")
  Assert.equal(panels["CHIKORITA"].gender, "male", "the new panel derives male")
end

-- Records the panel positions published after every tick until both
-- scrolls settle, keyed by species name.
---@param harness table
---@return table<string, integer[]> positions by species name
local function recordScroll(harness)
  local positions = { CHIKORITA = {}, SHEDINJA = {} }
  -- The recorder starts at the panels' rest positions: the choosing
  -- tick takes no step, so only later changes are scroll steps.
  local last = { CHIKORITA = 32, SHEDINJA = 112 }
  for _ = 1, 400 do
    local phase = phaseOf(harness)
    if phase ~= "scrolling" and phase ~= "choose" and phase ~= "acknowledge" then
      break
    end
    local panels = panelsBySpecies(harness)
    for species, _ in pairs(positions) do
      local panel = panels[species]
      if panel ~= nil and panel.y ~= last[species] then
        last[species] = panel.y
        positions[species][#positions[species] + 1] = panel.y
      end
    end
    if phase == "acknowledge" then
      break
    end
    step(harness, {})
  end
  return positions
end

---@param positions integer[]
---@param expected integer[]
---@param label string
local function assertPositions(positions, expected, label)
  Assert.equal(#positions, #expected, label .. " moves in exactly the source step count")
  for index, want in ipairs(expected) do
    Assert.equal(positions[index], want, label .. " step " .. index .. " follows floor(distance/4)")
  end
end

-- Yes keeps the new catch: the prompt closes, the panels scroll to
-- their source rest positions without snapping, the keep-new message
-- acknowledges, and only then does the stamped result publish.
function T.tests.yes_via_dpad_and_confirm_keeps_new_with_source_scroll()
  local service, factory = makeMonService()
  local previous = makeMon(factory, service, "SHEDINJA", "genderless", 1)
  local newMon = makeMon(factory, service, "CHIKORITA", "male", 0.5)
  local request = makeRequest("contest-c", "contest-c:choice:2", previous, newMon, 16)
  local harness = openScreen({ request = request })
  reachPrompt(harness)

  navigate(harness, "down")
  Assert.equal(promptOpenSelection(harness), "no", "a vertical edge toggles the prompt to No")
  navigate(harness, "up")
  Assert.equal(promptOpenSelection(harness), "yes", "either vertical edge toggles the prompt back")

  confirm(harness)
  waitUntil(harness, function()
    return phaseOf(harness) == "scrolling" or promptOpenSelection(harness) == nil
  end, 6000, "confirming Yes closes the prompt and starts the scroll")
  Assert.isNil(promptOpenSelection(harness), "the prompt closes before the scroll")

  local positions = recordScroll(harness)
  local expectedNewFinal, expectedNew = simulateScroll(32, 72)
  local expectedPrevFinal, expectedPrev = simulateScroll(112, 242)
  assertPositions(positions.CHIKORITA, expectedNew, "the new panel")
  assertPositions(positions.SHEDINJA, expectedPrev, "the previous panel")
  Assert.equal(positions.CHIKORITA[#positions.CHIKORITA], expectedNewFinal, "the new panel stops short of snapping")
  Assert.equal(positions.SHEDINJA[#positions.SHEDINJA], expectedPrevFinal, "the previous panel stops short of snapping")
  Assert.isNil(resultOf(harness), "no result publishes before the post-scroll acknowledgement")

  waitPrinted(harness, "acknowledge", 2)
  confirm(harness)
  Assert.isNil(resultOf(harness), "the result waits for the exit fade")
  waitPhase(harness, "complete")
  local result = assert(resultOf(harness), "Yes completes with a result")
  Assert.equal(result.choice, "keep_new", "Yes keeps the new catch")
  Assert.equal(result.sessionId, "contest-c", "the result carries the request session")
  Assert.equal(result.choiceId, "contest-c:choice:2", "the result carries the request choice")
  Assert.deepEqual(request, harness.snapshot, "the screen never rewrites the request snapshot")
  disposeScreen(harness)
  Assert.equal(harness.lease._releases(), 1, "the lease releases exactly once")
  Assert.equal(harness.graphicsAllocations, 0, "the headless journey never allocates host graphics")
end

-- No (by confirm after toggling, by the cancel button, and by touch)
-- keeps the previous catch and scrolls the panels the other way.
---@param drive fun(harness: table)
---@param sessionId string
local function verifyNoKeepsPrevious(drive, sessionId)
  local service, factory = makeMonService()
  local previous = makeMon(factory, service, "SHEDINJA", "genderless", 1)
  local newMon = makeMon(factory, service, "CHIKORITA", "male", 0.35)
  local request = makeRequest(sessionId, sessionId .. ":choice:2", previous, newMon, 16)
  local harness = openScreen({ request = request })
  reachPrompt(harness)
  drive(harness)
  waitUntil(harness, function()
    return phaseOf(harness) == "scrolling" or promptOpenSelection(harness) == nil
  end, 6000, "choosing No closes the prompt and starts the scroll")
  local positions = recordScroll(harness)
  local expectedNewFinal, expectedNew = simulateScroll(32, -50)
  local expectedPrevFinal, expectedPrev = simulateScroll(112, 72)
  assertPositions(positions.CHIKORITA, expectedNew, "the new panel")
  assertPositions(positions.SHEDINJA, expectedPrev, "the previous panel")
  Assert.equal(positions.CHIKORITA[#positions.CHIKORITA], expectedNewFinal, "the new panel rests short of -50")
  Assert.equal(positions.SHEDINJA[#positions.SHEDINJA], expectedPrevFinal, "the previous panel rests short of 72")
  waitPrinted(harness, "acknowledge", 3)
  confirm(harness)
  waitPhase(harness, "complete")
  local result = assert(resultOf(harness), "No completes with a result")
  Assert.equal(result.choice, "keep_previous", "No keeps the previous catch")
  Assert.equal(result.choiceId, sessionId .. ":choice:2", "the result carries the request choice")
  Assert.deepEqual(request, harness.snapshot, "the screen never rewrites the request snapshot")
  disposeScreen(harness)
  Assert.equal(harness.lease._releases(), 1, "the lease releases exactly once")
  Assert.equal(harness.graphicsAllocations, 0, "the headless journey never allocates host graphics")
end

function T.tests.no_via_dpad_confirm_keeps_previous()
  verifyNoKeepsPrevious(function(harness)
    navigate(harness, "down")
    Assert.equal(promptOpenSelection(harness), "no", "the prompt rests on No before confirming")
    confirm(harness)
  end, "contest-d")
end

function T.tests.no_via_cancel_button_keeps_previous()
  verifyNoKeepsPrevious(function(harness)
    cancel(harness)
  end, "contest-e")
end

function T.tests.no_via_touch_keeps_previous()
  verifyNoKeepsPrevious(function(harness)
    touchPromptRow(harness, "no")
  end, "contest-f")
end

function T.tests.yes_via_touch_keeps_new()
  local service, factory = makeMonService()
  local previous = makeMon(factory, service, "SHEDINJA", "genderless", 1)
  local newMon = makeMon(factory, service, "CHIKORITA", "male", 1)
  local request = makeRequest("contest-g", "contest-g:choice:2", previous, newMon, 16)
  local harness = openScreen({ request = request })
  reachPrompt(harness)
  touchPromptRow(harness, "yes")
  waitUntil(harness, function()
    return phaseOf(harness) == "scrolling" or promptOpenSelection(harness) == nil
  end, 6000, "touching Yes closes the prompt and starts the scroll")
  local positions = recordScroll(harness)
  Assert.equal(
    positions.CHIKORITA[#positions.CHIKORITA],
    select(1, simulateScroll(32, 72)),
    "touch Yes scrolls like confirm Yes"
  )
  waitPrinted(harness, "acknowledge", 2)
  touch(harness, 128, 96)
  waitPhase(harness, "complete")
  local result = assert(resultOf(harness), "touch Yes completes with a result")
  Assert.equal(result.choice, "keep_new", "touch Yes keeps the new catch")
  disposeScreen(harness)
  Assert.equal(harness.lease._releases(), 1, "the lease releases exactly once")
end

-- Touch commits on touch-down inside the row, exactly like the
-- native hitbox: focus loss or a release elsewhere afterwards
-- cannot unchoose the row the press landed on.
function T.tests.touch_down_on_a_row_commits_before_release_or_focus_loss()
  local service, factory = makeMonService()
  local previous = makeMon(factory, service, "SHEDINJA", "genderless", 1)
  local newMon = makeMon(factory, service, "CHIKORITA", "male", 1)
  local request = makeRequest("contest-h", "contest-h:choice:2", previous, newMon, 16)
  local harness = openScreen({ request = request })
  reachPrompt(harness)
  local hostX, hostY = hostPoint(harness, PROMPT_X + PROMPT_W / 2, PROMPT_Y + PROMPT_H + PROMPT_H / 2)
  step(harness, { { type = "pointer_down", pointerId = 9, x = hostX, y = hostY } })
  Assert.equal(phaseOf(harness), "choose", "the latched choice dwells before the scroll")
  Assert.isNil(resultOf(harness), "the latched choice settles nothing until completion")
  if type(harness.screen.cancelPointerCapture) == "function" then
    harness.screen:cancelPointerCapture()
  end
  step(harness, { { type = "pointer_up", pointerId = 9, x = hostX, y = hostY } })
  waitUntil(harness, function()
    return phaseOf(harness) == "scrolling" or promptOpenSelection(harness) == nil
  end, 6000, "the touch-down choice scrolls after its dwell")
  recordScroll(harness)
  waitPrinted(harness, "acknowledge", 3)
  confirm(harness)
  waitPhase(harness, "complete")
  Assert.equal(assert(resultOf(harness)).choice, "keep_previous", "the touched No row kept the previous catch")
  disposeScreen(harness)
end

-- Disposal mid-choice publishes no result and releases the lease once;
-- late input stays a no-op. A malformed request is refused at
-- construction instead of defaulting to a keeper.
function T.tests.dispose_mid_choice_settles_nothing_and_bad_requests_refuse()
  local service, factory = makeMonService()
  local previous = makeMon(factory, service, "SHEDINJA", "genderless", 1)
  local newMon = makeMon(factory, service, "CHIKORITA", "male", 1)
  local request = makeRequest("contest-i", "contest-i:choice:2", previous, newMon, 16)
  local harness = openScreen({ request = request })
  reachPrompt(harness)
  disposeScreen(harness)
  disposeScreen(harness)
  Assert.equal(harness.lease._releases(), 1, "double disposal releases the lease exactly once")
  Assert.isNil(resultOf(harness), "a disposed screen publishes no result")
  step(harness, { { type = "confirm" } })
  Assert.isNil(resultOf(harness), "input after disposal stays inert")

  local Screen = screenModule()
  local badRequest = makeRequest("contest-i", "contest-i:choice:3", previous, nil, 16)
  Assert.throws(function()
    return Screen.new({
      request = badRequest,
      lease = scriptedLease({ "ready" }, syntheticManifest()),
      monCatalog = harness.catalog,
      deriveMon = deriveMonFor(service, harness.catalog),
      measureDisplay = function()
        return harness.measurement
      end,
      text = {},
      windows = {},
      audio = {},
      monIconProvider = {},
      options = {},
    })
  end, "a request without its new catch is refused, never defaulted")
end

-- A failed preparation publishes the failure with no result and no
-- choice, and disposal still releases the lease exactly once.
function T.tests.frame_preparation_failure_faults_through_the_failure_channel()
  local service, factory = makeMonService()
  local caught = makeMon(factory, service, "EEVEE", "female", 1)
  local request = makeRequest("contest-k", "contest-k:choice:1", nil, caught, 18)
  local harness = openScreen({
    request = request,
    windows = {
      drawWindow = function() end,
      frameQuads = function()
        error("injected frame build failure", 0)
      end,
    },
  })
  waitUntil(harness, function()
    return phaseOf(harness) == "failed"
  end, 400, "the failed frame preparation surfaces")
  Assert.isTrue(
    tostring(errorOf(harness)):find("injected frame build failure", 1, true) ~= nil,
    "the frame failure reaches the status error instead of being discarded"
  )
  Assert.isNil(resultOf(harness), "a failed frame preparation publishes no result")
  disposeScreen(harness)
  Assert.equal(harness.lease._releases(), 1, "the failed screen releases its lease exactly once")
end

function T.tests.failed_preparation_publishes_no_choice()
  local service, factory = makeMonService()
  local caught = makeMon(factory, service, "EEVEE", "female", 1)
  local request = makeRequest("contest-j", "contest-j:choice:1", nil, caught, 18)
  local harness = openScreen({ request = request, script = { "pending", "failed" } })
  waitUntil(harness, function()
    return phaseOf(harness) == "failed" or errorOf(harness) ~= nil
  end, 400, "the failed preparation surfaces")
  Assert.isTrue(phaseOf(harness) == "failed" or errorOf(harness) ~= nil, "the failure is named on the status")
  Assert.isNil(resultOf(harness), "a failed screen publishes no result")
  disposeScreen(harness)
  disposeScreen(harness)
  Assert.equal(harness.lease._releases(), 1, "the failed screen releases its lease exactly once")
  Assert.equal(harness.graphicsAllocations, 0, "the failed journey never allocates host graphics")
end

-- Direct controller contracts: the source scroll is a pure fixed-
-- tick phase (no step on the choosing tick, one native step per
-- later tick regardless of input), the visual layer freezes at the
-- source 232 cutoff while the logical position continues, and the
-- cursor sprite lives from the compare message start until the
-- keeper is chosen.
local function directController(previous, textSpeed)
  local Controller = require("game.hgss.src.bugcontest.BugContestSwapController")
  local function derive(mon)
    return {
      speciesName = mon.name,
      level = mon.level,
      currentHp = mon.hp,
      maxHp = mon.maxHp,
      gender = "male",
      form = 0,
    }
  end
  return Controller.new({
    request = {
      sessionId = "direct-session",
      choiceId = "direct-session:choice:1",
      new = { name = "NEW", level = 9, hp = 5, maxHp = 20 },
      previous = previous,
    },
    deriveMon = derive,
    options = { textSpeed = textSpeed or "fast" },
  })
end

local function tickControllerUntil(controller, label, predicate)
  for _ = 1, 400 do
    if predicate(controller:view()) then
      return controller:view()
    end
    controller:updateFixed({})
  end
  error(label .. " never held", 0)
end

function T.tests.scroll_steps_every_tick_regardless_of_input_and_freezes_at_the_cutoff()
  local previous = { name = "PREV", level = 8, hp = 20, maxHp = 20 }
  local driven = directController(previous)
  local idle = directController(previous)
  tickControllerUntil(driven, "the prompt opens", function(view)
    return view.prompt ~= nil
  end)
  tickControllerUntil(idle, "the prompt opens", function(view)
    return view.prompt ~= nil
  end)

  -- The choosing tick latches the keeper into the eight-tick confirm
  -- dwell; no panel moves until the dwell ends, and the tick that
  -- begins the scroll still takes no scroll step.
  local startY = driven:view().panels[2].y
  driven:updateFixed({ { type = "confirm" } })
  idle:updateFixed({ { type = "confirm" } })
  Assert.equal(driven:phase(), "choose", "confirming Yes latches into the dwell before scrolling")
  Assert.equal(driven:view().panels[2].y, startY, "no scroll step lands during the confirm dwell")
  for _ = 1, 7 do
    driven:updateFixed({})
    idle:updateFixed({})
  end
  Assert.equal(driven:phase(), "scrolling", "the dwell ends into the scroll")
  Assert.equal(driven:view().panels[2].y, startY, "no scroll step lands on the tick the scroll begins")

  -- Every later tick steps once, with or without inert input.
  for _ = 1, 80 do
    if driven:phase() ~= "scrolling" then
      break
    end
    driven:updateFixed({ { type = "navigate", direction = "up" }, { type = "navigate", direction = "down" } })
    idle:updateFixed({})
    Assert.equal(driven:view().panels[1].y, idle:view().panels[1].y, "inert input never stalls the new panel")
    Assert.equal(driven:view().panels[2].y, idle:view().panels[2].y, "inert input never stalls the previous panel")
    Assert.equal(
      driven:view().panels[2].visualY,
      idle:view().panels[2].visualY,
      "inert input never stalls the visual layer"
    )
  end

  -- The previous panel's logical position settles by the source
  -- quarter-distance rule while its visual position freezes at the
  -- last step landing under 232.
  local panels = idle:view().panels
  local finalY, positions = simulateScroll(112, 242)
  local visualY = 112
  for _, y in ipairs(positions) do
    if y < 232 then
      visualY = y
    end
  end
  Assert.equal(panels[2].y, finalY, "the logical previous panel settles by the source rule")
  Assert.equal(panels[2].visualY, visualY, "the visual previous panel freezes at the 232 cutoff")
  Assert.isTrue(panels[2].visualY < 232, "the frozen visual layer never crosses the cutoff")
  Assert.equal(panels[2].anchorY, 112, "the panel keeps its tile-aligned anchor")
end

function T.tests.cursor_lives_from_compare_message_start_until_the_choice()
  local controller = directController({ name = "PREV", level = 8, hp = 20, maxHp = 20 })
  Assert.isFalse(controller:view().cursorVisible, "no cursor during the entry fade")
  local printing = tickControllerUntil(controller, "the compare message prints", function(view)
    return view.phase == "choose" and view.messageId == 1
  end)
  Assert.isTrue(printing.cursorVisible, "the cursor appears with the panels as the message starts")
  Assert.isNil(printing.prompt, "the prompt is not open yet")
  Assert.equal(printing.cursorTick, 0, "the cursor clip starts at panel creation")
  controller:updateFixed({})
  Assert.equal(controller:view().cursorTick, 1, "the cursor clip advances one tick per fixed tick")
  tickControllerUntil(controller, "the prompt opens", function(view)
    return view.prompt ~= nil
  end)
  Assert.isTrue(controller:view().cursorVisible, "the cursor stays through the open prompt")
  controller:updateFixed({ { type = "confirm" } })
  Assert.isFalse(controller:view().cursorVisible, "choosing a keeper hides the cursor")

  local first = directController(nil)
  tickControllerUntil(first, "the caught message prints", function(view)
    return view.phase == "show_caught"
  end)
  Assert.isFalse(first:view().cursorVisible, "a first catch never shows the choice cursor")
end

function T.tests.panel_numbers_use_the_native_number_printer_placements()
  local Surface = require("game.hgss.src.bugcontest.BugContestSwapMenuSurface")
  local function record(stem, width)
    return { path = stem, width = width, height = 8, origin = { x = 0, y = 0 } }
  end
  local digits = {}
  for digit = 0, 9 do
    digits[digit + 1] = record("digit-" .. digit .. ".g4im", 8)
  end
  local glyphs = { digits = digits, slash = record("slash.g4im", 8), level = record("level.g4im", 16) }
  local function paths(placements)
    local out = {}
    for _, placement in ipairs(placements) do
      out[#out + 1] = placement.record.path .. "@" .. placement.x .. "," .. placement.y
    end
    return out
  end
  -- One-digit level: the 16px level bitmap at the origin, then the
  -- digit in the third cell of the field beginning 16px later.
  Assert.deepEqual(
    paths(Surface.numberPlacements(9, "level", glyphs, 10, 20)),
    { "level.g4im@10,20", "digit-9.g4im@42,20" },
    "a one-digit level prints its bitmap then the third digit cell"
  )
  -- Three-digit level fills every cell from the field origin.
  Assert.deepEqual(
    paths(Surface.numberPlacements(123, "level", glyphs, 10, 20)),
    { "level.g4im@10,20", "digit-1.g4im@26,20", "digit-2.g4im@34,20", "digit-3.g4im@42,20" },
    "a three-digit level fills the field after its bitmap"
  )
  -- Current HP is the unprefixed field at its window origin.
  Assert.deepEqual(
    paths(Surface.numberPlacements(5, nil, glyphs, 0, 0)),
    { "digit-5.g4im@16,0" },
    "a one-digit current HP right-aligns in its unprefixed field"
  )
  -- Maximum HP prints the 8px slash at the origin, but the number
  -- field still begins 16 pixels later (two-digit value).
  Assert.deepEqual(
    paths(Surface.numberPlacements(20, "slash", glyphs, 100, 8)),
    { "slash.g4im@100,8", "digit-2.g4im@124,8", "digit-0.g4im@132,8" },
    "the slash prefix still advances the field by sixteen pixels"
  )
end

-- Printer pacing follows the native 8/4/1 frame delays with no
-- settle padding: one press during printing reveals one glyph, a
-- held press cascades one glyph per tick, and same-tick prompt
-- edges settle by the native confirm-over-navigate priority into
-- the eight-tick dwell.
function T.tests.printer_pace_speedup_priority_and_confirm_dwell_follow_the_source()
  local controller = directController({ name = "PREV", level = 8, hp = 20, maxHp = 20 }, "slow")
  local tokens = {}
  for _ = 1, 10 do
    tokens[#tokens + 1] = { kind = "glyph" }
  end
  tokens[#tokens + 1] = { kind = "eos" }
  controller:bindMessages({ [1] = tokens })
  local printing = tickControllerUntil(controller, "the compare message prints", function(view)
    return view.phase == "choose" and view.printerWaiting == true
  end)
  Assert.equal(printing.revealedGlyphs, 0, "printing starts at the first glyph delay")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(controller:view().revealedGlyphs, 1, "one press advances exactly one glyph")
  Assert.isTrue(controller:view().printerWaiting, "one press never completes the message")
  controller:updateFixed({ { type = "confirm", ["repeat"] = true } })
  Assert.equal(controller:view().revealedGlyphs, 2, "a held press cascades one glyph per tick")
  tickControllerUntil(controller, "the prompt opens", function(view)
    return view.prompt ~= nil
  end)
  controller:updateFixed({ { type = "navigate", direction = "down" }, { type = "confirm" } })
  Assert.equal(controller:view().choice, "keep_new", "confirm beats a same-tick navigate edge")
  Assert.equal(controller:phase(), "choose", "the latched choice dwells before scrolling")
  Assert.isTrue(controller:view().prompt.confirming, "the prompt reports its confirm dwell")
  for _ = 1, 6 do
    controller:updateFixed({})
  end
  Assert.equal(controller:phase(), "choose", "the dwell lasts its full eight ticks")
  controller:updateFixed({})
  Assert.equal(controller:phase(), "scrolling", "the scroll begins when the dwell completes")
end

-- The project-only fastest stop resolves through the shared text
-- policy: its two-glyph budget reveals two glyphs per tick instead
-- of falling back to the mid pace.
function T.tests.printer_fastest_reveals_two_glyphs_per_tick()
  local controller = directController({ name = "PREV", level = 8, hp = 20, maxHp = 20 }, "fastest")
  local tokens = {}
  for _ = 1, 10 do
    tokens[#tokens + 1] = { kind = "glyph" }
  end
  tokens[#tokens + 1] = { kind = "eos" }
  controller:bindMessages({ [1] = tokens })
  local printing = tickControllerUntil(controller, "the compare message prints", function(view)
    return view.phase == "choose" and view.printerWaiting == true
  end)
  Assert.equal(printing.revealedGlyphs, 0, "printing starts before the first tick")
  controller:updateFixed({})
  Assert.equal(controller:view().revealedGlyphs, 2, "fastest reveals its two-glyph budget in one tick")
  for _ = 1, 4 do
    controller:updateFixed({})
  end
  Assert.isTrue(controller:view().prompt ~= nil, "ten glyphs finish printing in five fastest ticks")
end

return T
