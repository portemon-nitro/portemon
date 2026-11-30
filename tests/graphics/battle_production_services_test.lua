-- Presented-battle coverage through the real production services: the
-- field-local envelope builds its preparation services with the live host
-- graphics namespace (never the test-only image map), the real battle
-- screen prepares through them against the staged cache, and production
-- frames render to a canvas with real staged pixels. Steady native frames
-- reuse their resolved images instead of decoding and uploading again. A
-- second leg forces a preparation failure and proves the deterministic failed state with
-- context: no raise, no held cue mistaken for success, no blank success.

local Assert = require("tests.support.Assert")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local FakeGraphics = require("tests.support.FakeGraphics")
local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
local CacheFs = require("libs.storage.src.CacheFs")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldWindowRenderer = require("libs.hgss.src.ui.FieldWindowRenderer")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local MonCache = require("libs.assets.src.MonCache")
local RomImporter = require("romdump.src.source.RomImporter")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local SCENE_KEY = "general/grass/day"
local SAD_SCENE_KEY = "city/sand/night"
local LEAD_SPECIES = "CHIKORITA"
local FOE_SPECIES = "RATTATA"
local TICK = 1 / 60
local DRIVE_BUDGET = 1200

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  return versions
end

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
    signature = "battle-production-services:compact",
  }
end

local function nativeMeasurement()
  return {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
    ),
    pixelRatio = 1,
    signature = "battle-production-services:native",
  }
end

local function quantize(channel)
  return math.floor(channel * 255 + 0.5)
end

local function imageDataDigest(data)
  local hash = 2166136261
  for y = 0, data:getHeight() - 1 do
    for x = 0, data:getWidth() - 1 do
      local red, green, blue, alpha = data:getPixel(x, y)
      for _, channel in ipairs({ red, green, blue, alpha }) do
        hash = (hash * 16777619 + quantize(channel)) % 4294967296
      end
    end
  end
  return hash
end

-- Counts host pixels covered by any opaque sample.
---@param data table readable pixels under census
---@param rect table host rectangle under census
---@return integer covered pixels
local function countInk(data, rect)
  local count = 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local _, _, _, alpha = data:getPixel(x, y)
      if alpha > 0 then
        count = count + 1
      end
    end
  end
  return count
end

-- Counts host pixels whose quantized color exactly matches the given
-- 0..255 triple with a fully opaque sample.
---@param data table readable pixels under census
---@param rect table host rectangle under census
---@param want integer[] exact 0..255 triple under census
---@return integer exact matches
local function countColor(data, rect, want)
  local count = 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local red, green, blue, alpha = data:getPixel(x, y)
      if
        quantize(alpha) == 255
        and quantize(red) == want[1]
        and quantize(green) == want[2]
        and quantize(blue) == want[3]
      then
        count = count + 1
      end
    end
  end
  return count
end

-- Counts green-dominant opaque pixels: the staged gauge art shades the
-- health fill across a green gradient instead of a single flat channel
-- triple, so an exact triple never occurs while the bar still paints.
local function countBarGreen(data, rect)
  local count = 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local red, green, blue, alpha = data:getPixel(x, y)
      local r, g, b = quantize(red), quantize(green), quantize(blue)
      if quantize(alpha) == 255 and g >= 150 and g > r + 30 and g > b + 30 then
        count = count + 1
      end
    end
  end
  return count
end

local function hostRect(frame, local_)
  return { x = frame.x + local_.x, y = frame.y + local_.y, width = local_.width, height = local_.height }
end

-- The production field composition borrows its battle text and window
-- services over the shared field renderers: the staged field font draws
-- the wording and the staged frame strip borders the docks.
---@param scope table test-owned graphics scope
---@param cacheFs table versioned derived cache
---@param versionId string ready game version under test
---@return table text services
---@return table window services
local function productionDrawServices(scope, cacheFs, versionId)
  local uiManifest =
    assert(cacheFs:loadLua(FieldUiAssetCache.manifestPath()), versionId .. " loads its field-UI manifest")
  Assert.isTrue(FieldUiAssetCache.validateManifest(uiManifest), versionId .. " carries a valid field-UI manifest")
  local textRenderer = scope:own(FieldTextRenderer.new({ cacheFs = cacheFs }))
  local windowRenderer = scope:own(FieldWindowRenderer.new({ cacheFs = cacheFs, manifest = uiManifest }))
  local frames = assert(uiManifest.dialogueFrames, versionId .. " carries dialogue frames")
  Assert.notNil(frames.frameTiles[0], versionId .. " carries the default frame strip")
  local text = { fontDef = textRenderer.fontDef }
  function text.drawText(content, x, y)
    return textRenderer:drawText(content, x, y)
  end
  if type(textRenderer.drawTextWithPalette) == "function" then
    function text.drawTextWithPalette(content, x, y, palette)
      return textRenderer:drawTextWithPalette(content, x, y, palette)
    end
  end
  function text.measure(content)
    return { width = textRenderer:textWidth(content), height = 16 }
  end
  function text.windowBackgroundColor()
    return textRenderer:windowBackgroundColor()
  end
  function text.textWidth(content)
    return textRenderer:textWidth(content)
  end
  local windows = {}
  local function frameIndexOf(frameKey)
    if frameKey == nil or frameKey == "default" then
      return 0
    end
    error("unknown battle frame: " .. tostring(frameKey), 0)
  end
  function windows.drawWindow(box, frameKey, background)
    return windowRenderer:drawWindow(box, frameIndexOf(frameKey), background)
  end
  function windows.drawApplicationFrame(box, frameKey)
    return windowRenderer:drawApplicationFrame(box, frameIndexOf(frameKey))
  end
  return text, windows
end

local function recordingAudio()
  local audio = { plays = {} }
  function audio.play(name)
    audio.plays[#audio.plays + 1] = name
    return true
  end
  return audio
end

local function recordingText()
  local text = { draws = {} }
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(content, x, y)
    text.draws[#text.draws + 1] = { content = content, x = x, y = y }
  end
  return text
end

local function recordingWindows()
  local windows = { calls = {}, background = { 0, 0, 0, 1 } }
  function windows.drawWindow(box, frameKey, background)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  function windows.drawApplicationFrame(box, frameKey)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey }
  end
  return windows
end

-- A cache view hiding one staged path so preparation fails
-- deterministically no matter how the corpus grows around it.
---@param real table versioned derived cache under wrapping
---@param hiddenPath string cache-relative staged path reported as missing
---@return table cache view delegating every other read
local function hidingCacheFs(real, hiddenPath)
  local wrapper = { versionId = real.versionId }
  function wrapper.read(_, path)
    if path == hiddenPath then
      return nil
    end
    return real:read(path)
  end
  function wrapper.loadLua(_, path)
    return real:loadLua(path)
  end
  return wrapper
end

---@param descriptor table launch descriptor under building
---@return table fresh presentation port behind a fresh production screen
local function buildPort(envelope, descriptor)
  return envelope:factory()(descriptor)
end

-- The test owns request observations at the production service seam; the
-- envelope itself carries only current launch state.
local function recordPreparationDemands(envelope)
  local demands = {}
  local prepare = envelope._services.prepare
  function envelope._services.prepare(demand)
    demands[#demands + 1] = demand
    return prepare(demand)
  end
  return demands
end

-- The selected-game leaf demand host behind the staged launches: strict
-- C01 selector validation answering ready with every demand recorded.
-- The suite's prepared cache stages the named leaf receipts, so ready
-- answers resolve through the real staged records; malformed selectors
-- fail closed and nothing prefetches a family.
---@return table leaf host carrying its derived assets and recordings
local function readyLeafHost()
  local host = { asks = {} }
  local derived = {}
  function derived.requestBattleTrainerPicture(selector, urgency)
    assert(
      type(selector) == "string"
        and (selector:match("^front:[A-Z][A-Z0-9_]*$") ~= nil or selector:match("^back:[A-Z][A-Z0-9_]*$") ~= nil),
      "battle trainer picture demand carries its front:CLASS or back:CLASS selector"
    )
    host.asks[#host.asks + 1] = { kind = "battle-trainer-picture", selector = selector, urgency = urgency }
    return true, nil
  end
  function derived.requestBattleBall(selector, urgency)
    assert(
      type(selector) == "string" and selector:match("^ball:[A-Z][A-Z0-9_]*$") ~= nil,
      "battle ball demand carries its ball:ITEM selector"
    )
    host.asks[#host.asks + 1] = { kind = "battle-ball", selector = selector, urgency = urgency }
    return true, nil
  end
  function derived.requestBattleEvolution(urgency)
    host.asks[#host.asks + 1] = { kind = "battle-evolution", selector = "global", urgency = urgency }
    return true, nil
  end
  function derived.requestAudioBank(bankId, urgency)
    host.asks[#host.asks + 1] = { kind = "audio-bank", selector = bankId, urgency = urgency }
    return true, nil
  end
  host.derivedAssets = derived
  return host
end

---@return table stub launch host holding its phase with recorded notifications
local function stubHost()
  local host = { notifies = {} }
  function host.status()
    return { phase = "leaving" }
  end
  function host.advance() end
  function host.submit(_)
    return true
  end
  function host.notify(event)
    host.notifies[#host.notifies + 1] = event
  end
  return host
end

local function moveChoice(id, name, pp, maxPp, moveType, slot)
  return {
    role = "move",
    id = id,
    enabled = true,
    display = { name = name, pp = pp, maxPp = maxPp, type = moveType },
    choice = { kind = "attack", payload = { moveSlot = slot, target = { kind = "position", position = 2 } } },
  }
end

-- Resolves one staged exact portrait selector for the species and facing
-- through the derived cache, preferring the plain male cell: demands
-- name exact canonical selectors only, so the synthetic opening packet
-- must carry them (never shorthand) for the demand to grow and the
-- send-out cue to resolve through the production drawables.
---@param cacheFs table versioned derived cache under inspection
---@param species string staged species under lookup
---@param facing string "back" for own sprites, "front" for foes
---@return string exact canonical portrait selector with a ready staged page
local function stagedPortraitSelector(cacheFs, species, facing)
  local portraits =
    assert(cacheFs:loadLua(MonCache.portraitManifestPath()), "the staged cache carries its portrait manifest")
  local entries = assert(portraits.entries, "the staged cache plans its portrait entries")
  local fallback = nil
  local keys = {}
  for selector in pairs(entries) do
    keys[#keys + 1] = selector
  end
  table.sort(keys)
  for _, selector in ipairs(keys) do
    local entry = entries[selector]
    local isBack = selector:sub(-5) == "/back"
    local pageId = type(entry) == "table" and entry.pageId or nil
    local marker = type(pageId) == "number" and cacheFs:read(MonCache.portraitPageMarkerPath(pageId)) or nil
    if
      selector:sub(1, #species + 1) == species .. "/"
      and ((facing == "back") == isBack)
      and type(pageId) == "number"
      and type(marker) == "string"
      and MonCache.isPageReady(cacheFs, "portraits", pageId, marker)
    then
      if selector:find("/male/plain", 1, true) ~= nil then
        return selector
      end
      fallback = fallback or selector
    end
  end
  assert(fallback ~= nil, "the staged cache stages a ready " .. facing .. " portrait for " .. species)
  return fallback --[[@as string]]
end

local function openingPacket(launchId, portraits)
  local after = {
    participants = {
      { participant = 1, side = 1, controller = "player" },
      { participant = 2, side = 2, controller = "wild" },
    },
    playerTrainer = { classKey = "PKMN_TRAINER_ETHAN", name = "ETHAN" },
    foeTrainers = {},
    own = {
      {
        combatant = 0,
        side = 1,
        species = LEAD_SPECIES,
        form = 0,
        selector = "back",
        portraitSelector = portraits.leadBack,
        name = LEAD_SPECIES,
        ballKey = "POKE_BALL",
        level = 9,
        hp = 30,
        maxHp = 30,
        experience = 120,
      },
      {
        combatant = 1,
        side = 1,
        species = LEAD_SPECIES,
        form = 0,
        selector = "back",
        portraitSelector = portraits.leadBack,
        name = LEAD_SPECIES,
        ballKey = "POKE_BALL",
        level = 9,
        hp = 28,
        maxHp = 28,
        experience = 100,
      },
    },
    foes = {
      {
        combatant = 2,
        side = 2,
        species = FOE_SPECIES,
        form = 0,
        selector = "front",
        portraitSelector = portraits.foeFront,
        name = FOE_SPECIES,
        level = 3,
        hp = 12,
        maxHp = 12,
      },
    },
  }
  local options = {
    actors = {
      {
        kind = "command",
        choices = {
          moveChoice("move:0", "TACKLE", 35, 35, "NORMAL", 0),
          moveChoice("move:1", "GROWL", 40, 40, "NORMAL", 1),
          { role = "run", enabled = true, choice = { kind = "run", payload = {} } },
        },
      },
    },
  }
  return {
    launchId = launchId,
    packetId = 1,
    -- The opening pictures no change yet: the shared view behind both
    -- edges carries the selected leaves through the launch-leaf gate,
    -- matching the migrated presented-battle packets.
    before = after,
    after = after,
    events = {},
    request = {
      requestId = 7,
      epoch = 1,
      controller = "player",
      actors = { { kind = "command" } },
      legalChoices = { kinds = { "attack", "item", "switch", "run" } },
      options = options,
    },
  }
end

-- Pumps one envelope until its port enters: preparation runs inside the
-- fixed updates, so arrival proves the exact demand validated and every
-- required member resolved through the production services.
---@param envelope table live presented-battle envelope under driving
---@param port table fresh presentation port under driving
---@param launchId string owning launch identity under driving
---@param versionId string ready game version under test
local function driveToEnter(envelope, port, launchId, versionId)
  local ticks = 0
  while ticks < DRIVE_BUDGET do
    envelope:updateFixed(TICK)
    ticks = ticks + 1
    if port.enter({ launchId = launchId, kind = "wild", encounterPaletteRestoreType = "wild" }) then
      return
    end
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.001)
    end
  end
  local screen = envelope:liveScreen()
  local status = screen ~= nil and screen:status() or nil
  error(
    versionId
      .. " enters its staged launch (mode="
      .. tostring(status ~= nil and status.mode)
      .. " err="
      .. tostring(status ~= nil and status.error)
      .. ")",
    0
  )
end

-- Presents the opening packet and pumps until the command request is
-- exposed: arrival proves the portrait demand grew and the send-out cues
-- drained through the production drawables.
---@param envelope table live presented-battle envelope under driving
---@param port table entered presentation port under driving
---@param launchId string owning launch identity under driving
---@param versionId string ready game version under driving
---@param portraits table exact staged portrait selectors under demand
local function driveToCommand(envelope, port, launchId, versionId, portraits)
  port.present(openingPacket(launchId, portraits))
  local ticks = 0
  while ticks < DRIVE_BUDGET do
    local screen = envelope:liveScreen()
    if screen ~= nil then
      local mode = screen:status().mode
      if
        mode == "intro"
        or mode == "narration"
        or mode == "outcome"
        or screen._timeline:messageActive()
        or screen._timeline:levelUpStats() ~= nil
      then
        screen:input({ { type = "confirm" } })
      end
    end
    envelope:updateFixed(TICK)
    ticks = ticks + 1
    screen = envelope:liveScreen()
    local status = screen ~= nil and screen:status() or nil
    if status ~= nil and status.request ~= nil then
      Assert.equal(status.mode, "command", versionId .. " rests on the command view")
      return
    end
    Assert.isTrue(
      status == nil or status.mode ~= "failed",
      versionId .. " never fails its staged launch: " .. tostring(status ~= nil and status.error)
    )
  end
  error(versionId .. " exposes its command request", 0)
end

---@param screen table live battle screen under test
---@param versionId string ready game version under test
---@return table resolved plan carrying panes and content
local function livePlan(screen, versionId)
  local status = screen:status()
  local plan = assert(status.presentation, versionId .. " publishes its plan")
  Assert.isTrue(type(plan.panes) == "table" and #plan.panes > 0, versionId .. " plans its panes")
  return plan
end

---@param plan table resolved plan under test
---@param versionId string ready game version under test
---@return integer canvas width covering every pane at unit scale
---@return integer canvas height covering every pane at unit scale
local function canvasSize(plan, versionId)
  local width, height = 0, 0
  for _, pane in ipairs(plan.panes) do
    local placement = assert(pane.placement, versionId .. " places its panes")
    Assert.equal(placement.pixelScale, 1, versionId .. " keeps canonical coordinates")
    local frame = assert(placement.frame, versionId .. " frames its panes")
    width = math.max(width, frame.x + frame.width)
    height = math.max(height, frame.y + frame.height)
  end
  Assert.isTrue(width > 0 and height > 0, versionId .. " covers its panes")
  return width, height
end

-- Runs one battle draw under decode/upload counters: silent while the
-- frame reuses its resolved images, noisy while it still adopts late
-- arrivals.
---@param render fun() one production frame under measurement
---@return integer decoded ImageData constructions behind the frame
---@return integer uploaded GPU images behind the frame
local function countFrameDraws(render)
  local realNewImageData, realNewImage = love.image.newImageData, love.graphics.newImage
  local decoded, uploaded = 0, 0
  love.image.newImageData = function(...)
    decoded = decoded + 1
    return realNewImageData(...)
  end
  love.graphics.newImage = function(...)
    uploaded = uploaded + 1
    return realNewImage(...)
  end
  local ok, failure = pcall(render)
  love.image.newImageData, love.graphics.newImage = realNewImageData, realNewImage
  if not ok then
    error(failure, 0)
  end
  return decoded, uploaded
end

-- Settles the live battle to a genuinely steady frame before a
-- steadiness assertion: battler portrait cells resolve on their own
-- draws (a pending page draws nothing and its ticket lands on a later
-- draw), so the frame right after the command drive can still be
-- missing late arrivals that the next frame resolves. Pumps bounded
-- draws, yielding briefly for worker decodes between unsettled frames,
-- until two consecutive draws decode and upload nothing; later frames reuse
-- the resolved images.
---@param versionId string ready game version under test
---@param render fun() one production frame under measurement
local function settleBattleFrames(versionId, render)
  local quiet = 0
  for _ = 1, 120 do
    local decoded, uploaded = countFrameDraws(render)
    if decoded == 0 and uploaded == 0 then
      quiet = quiet + 1
      if quiet == 2 then
        return
      end
    else
      quiet = 0
    end
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
  end
  Assert.isTrue(quiet == 2, versionId .. " settles its battle frame without late image resolves")
end

-- A full presented launch renders production frames with real staged
-- assets: the envelope uploads the staged scene, menu, HUD, and portrait
-- pixels through the live host graphics, the exact demand carries the
-- staged audio roles beside the scene and portrait pages, and two
-- renders are pixel-identical with scene, prompt, command, and health
-- ink on the canvas.
function T.presented_launch_renders_real_staged_frames(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the production battle coverage needs a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local manifest = BattlePresentationCache.load(cacheFs)
    Assert.isTrue(manifest.verified == true, versionId .. " stages the verified battle manifest")
    local wildRole = assert(manifest.audioRoles.wild, versionId .. " stages its wild music role")
    local text, windows = productionDrawServices(scope, cacheFs, versionId)
    -- Real staged pixels draw through the session image owner: the real
    -- pool classifies through its own worker, following the migrated
    -- starter-ball/map-renderer/bag precedent (fake leases can never reach
    -- the real GPU backend or satisfy staged-pixel assertions).
    -- Real staged pixels draw through the selected session image owner:
    -- one worker and one decoded budget per test, released after the pool.
    local imagesRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
    local images =
      ImageAssetPool.new(cacheFs, { queue = imagesRuntime.preparationQueue, decoded = imagesRuntime.decoded })
    scope:own({
      release = function()
        images:dispose()
      end,
    })
    local envelope = FieldBattlePresentation.new({
      splRandomState = { state = 0 },
      cacheFs = cacheFs,
      graphics = love.graphics,
      windows = windows,
      text = text,
      audio = recordingAudio(),
      measureDisplay = compactMeasurement,
      derivedAssets = readyLeafHost().derivedAssets,
      imagePool = images,
    })
    local launchId = "battle-production"
    local demands = recordPreparationDemands(envelope)
    local host = stubHost()
    local port = buildPort(envelope, {
      launchId = launchId,
      kind = "wild",
      environment = { sceneKey = SCENE_KEY },
      host = host,
    })
    local canvas = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true }))
    love.graphics.setCanvas(canvas)
    driveToEnter(envelope, port, launchId, versionId)
    Assert.isTrue(#demands >= 1, versionId .. " prepares its exact launch demand")
    local first = demands[1]
    Assert.deepEqual(first.scenes, { SCENE_KEY }, versionId .. " demands exactly its staged scene")
    Assert.isTrue(
      type(first.audio) == "table" and type(first.audio.roles) == "table" and #first.audio.roles > 0,
      versionId .. " demands its staged audio roles beside the scene"
    )
    local carriesWild = false
    for _, role in ipairs(first.audio.roles) do
      if role == wildRole then
        carriesWild = true
      end
    end
    Assert.isTrue(carriesWild, versionId .. " demands its staged wild music role")
    local portraits = {
      leadBack = stagedPortraitSelector(cacheFs, LEAD_SPECIES, "back"),
      foeFront = stagedPortraitSelector(cacheFs, FOE_SPECIES, "front"),
    }
    driveToCommand(envelope, port, launchId, versionId, portraits)
    local grown = demands
    local pages, cries = {}, {}
    for _, demand in ipairs(grown) do
      for _, page in ipairs(demand.pages or {}) do
        pages[page] = true
      end
      for _, cry in ipairs(demand.audio ~= nil and demand.audio.cries or {}) do
        cries[cry] = true
      end
    end
    Assert.isTrue(pages[portraits.leadBack] == true, versionId .. " grows its lead portrait demand")
    Assert.isTrue(pages[portraits.foeFront] == true, versionId .. " grows its foe portrait demand")
    Assert.isTrue(cries["cry:" .. LEAD_SPECIES] == true, versionId .. " demands its lead cry")
    Assert.isTrue(cries["cry:" .. FOE_SPECIES] == true, versionId .. " demands its foe cry")
    local screen = assert(envelope:liveScreen(), versionId .. " keeps its live screen")
    local plan = livePlan(screen, versionId)
    Assert.isTrue(plan.content.compact == true, versionId .. " resolves the compact plan")
    local width, height = canvasSize(plan, versionId)
    Assert.equal(width, 256, versionId .. " keeps the compact canvas width")
    Assert.equal(height, 192, versionId .. " keeps the compact canvas height")
    local frame = assert(plan.panes[1].placement.frame, versionId .. " frames its compact pane")
    local content = assert(plan.content, versionId .. " carries its compact content")

    local function render()
      love.graphics.setCanvas(canvas)
      love.graphics.clear(0, 0, 0, 0)
      Assert.isTrue(
        envelope:drawBattle({ graphics = love.graphics, text = text, windows = windows }),
        versionId .. " draws its live battle"
      )
      love.graphics.setCanvas()
      return scope:own(canvas:newImageData())
    end
    settleBattleFrames(versionId, render)
    local firstPixels = render()
    local secondPixels = render()

    Assert.equal(
      imageDataDigest(firstPixels),
      imageDataDigest(secondPixels),
      versionId .. " renders its production frames deterministically"
    )
    local sceneBox = hostRect(frame, content.scene)
    Assert.isTrue(
      countInk(firstPixels, sceneBox) > 20000,
      versionId .. " fills the scene viewport with staged scene ink"
    )
    local promptBox = hostRect(frame, content.prompt.content)
    Assert.isTrue(countInk(firstPixels, promptBox) > 100, versionId .. " prints prompt text ink")
    local cells = assert(content.commands.cells, versionId .. " carries its command cells")
    Assert.equal(#cells, 4, versionId .. " lays out four command cells")
    for _, cell in ipairs(cells) do
      Assert.isTrue(
        countInk(firstPixels, hostRect(frame, cell)) > 30,
        versionId .. " prints the " .. tostring(cell.id) .. " command label"
      )
    end
    local hud = assert(content.hud, versionId .. " carries its compact HUD")
    for _, side in ipairs({ { box = hud.enemy, label = "enemy" }, { box = hud.player, label = "player" } }) do
      local bar = assert(side.box.bar, versionId .. " carries its " .. side.label .. " bar")
      Assert.isTrue((bar.fraction or 0) > 0, versionId .. " fills the " .. side.label .. " health bar")
      -- Single-battle health bars are native tile work sampled from the
      -- staged strip, not flat rectangles at the plan rect: the bar-ink
      -- census covers the whole HUD box.
      Assert.isTrue(
        countBarGreen(firstPixels, hostRect(frame, side.box)) > 10,
        versionId .. " draws the " .. side.label .. " health bar"
      )
    end
    for _, event in ipairs(host.notifies) do
      Assert.isTrue(event ~= "screen-failed", versionId .. " never fails its staged launch")
    end
    love.graphics.setCanvas()
    envelope:dispose()
  end
end

-- A cold global and scene stay covered without a screen until the worker
-- publishes: the admitted port stays unacknowledged with no live screen
-- and no painted frame while pending, then exactly one staged-backed
-- screen enters and renders staged scene ink deterministically.
function T.cold_global_and_scene_build_one_verified_screen(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the cold battle coverage needs a ready user-owned ROM with a derived cache")
  end
  local BattleScreenState = require("game.hgss.src.battle.BattleScreenState")
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local manifest = BattlePresentationCache.load(cacheFs)
    Assert.isTrue(manifest.verified == true, versionId .. " stages the verified battle manifest")
    local wildRole = assert(manifest.audioRoles.wild, versionId .. " stages its wild music role")
    local manifestPath = BattlePresentationCache.manifestPath()
    local recordPath = BattlePresentationCache.scenePath(SCENE_KEY)
    local imagePath = BattlePresentationCache.sceneImagePath(SCENE_KEY)
    local revealed = false
    local view = { versionId = cacheFs.versionId }
    function view.loadLua(_, path)
      if not revealed and (path == manifestPath or path == recordPath) then
        return nil
      end
      return cacheFs:loadLua(path)
    end
    function view.read(_, path)
      if not revealed and path == imagePath then
        return nil
      end
      return cacheFs:read(path)
    end
    function view.exists(_, path, expectedType)
      if not revealed and path == imagePath then
        return false
      end
      return cacheFs:exists(path, expectedType)
    end
    -- The session image owner resolves immutable references exactly like the
    -- installed view. The pending global/scene *records* above are what hold the
    -- reveal; payload references delegate, so a demand issued after the reveal
    -- resolves its staged bytes.
    function view.resolveAsset(_, relativePath)
      return cacheFs:resolveAsset(relativePath)
    end
    function view.readData(_, relativePath)
      return cacheFs:readData(relativePath)
    end
    function view.getDirectoryItems(_, relativePath)
      return cacheFs:getDirectoryItems(relativePath)
    end
    function view.getInfo(_, relativePath)
      return cacheFs:getInfo(relativePath)
    end
    function view.resolve(_, relativePath)
      return cacheFs:resolve(relativePath)
    end
    local worker = { ready = nil, failure = nil, asks = {} }
    local leafHost = readyLeafHost()
    local derivedAssets = {}
    function derivedAssets.requestBattleScene(key, urgency)
      worker.asks[#worker.asks + 1] = { key = key, urgency = urgency }
      return worker.ready, worker.failure
    end
    -- The hidden global stays pending until the worker publishes: the
    -- envelope upgrades its planning manifest through this host answer,
    -- so an early ready would fail closed on the hidden bytes instead
    -- of waiting for the reveal.
    function derivedAssets.requestBattlePresentation(_)
      return revealed, nil
    end
    derivedAssets.requestBattleTrainerPicture = leafHost.derivedAssets.requestBattleTrainerPicture
    derivedAssets.requestBattleBall = leafHost.derivedAssets.requestBattleBall
    derivedAssets.requestBattleEvolution = leafHost.derivedAssets.requestBattleEvolution
    local host = { phase = "leaving", notifies = {} }
    function host.status()
      return { phase = host.phase }
    end
    function host.advance() end
    function host.submit(_)
      return true
    end
    function host.notify(event, reason)
      host.notifies[#host.notifies + 1] = { event = event, reason = reason }
    end
    local realNew = BattleScreenState.new
    local constructions = {}
    BattleScreenState.new = function(opts)
      constructions[#constructions + 1] = { manifest = opts ~= nil and opts.manifest or nil }
      return realNew(opts)
    end
    local ok, failure = xpcall(function()
      local text, windows = productionDrawServices(scope, cacheFs, versionId)
      -- Real staged pixels draw through the session image owner (see the
      -- presented launch above); the hiding view still governs cache
      -- reads for the pending/ready progression.
      -- Real staged pixels draw through the selected session image owner:
      -- one worker and one decoded budget per test, released after the pool.
      local imagesRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
      local images =
        ImageAssetPool.new(view, { queue = imagesRuntime.preparationQueue, decoded = imagesRuntime.decoded })
      scope:own({
        release = function()
          images:dispose()
        end,
      })
      local envelope = FieldBattlePresentation.new({
        splRandomState = { state = 0 },
        cacheFs = view,
        graphics = love.graphics,
        windows = windows,
        text = text,
        audio = recordingAudio(),
        measureDisplay = compactMeasurement,
        derivedAssets = derivedAssets,
        imagePool = images,
      })
      local launchId = "battle-cold-global"
      local demands = recordPreparationDemands(envelope)
      local port = buildPort(envelope, {
        launchId = launchId,
        kind = "wild",
        environment = { sceneKey = SCENE_KEY },
        host = host,
      })
      Assert.isNil(envelope:liveScreen(), versionId .. " holds no screen while its global builds")
      Assert.equal(#constructions, 0, versionId .. " constructs no screen before the worker publishes")
      for _ = 1, 30 do
        envelope:updateFixed(TICK)
      end
      Assert.isFalse(
        port.enter({ launchId = launchId, kind = "wild", encounterPaletteRestoreType = "wild" }),
        versionId .. " stays unacknowledged while pending"
      )
      Assert.isFalse(port.ready(), versionId .. " never reads interactive while pending")
      Assert.isNil(envelope:liveScreen(), versionId .. " still holds no screen while pending")
      Assert.isTrue(#worker.asks >= 1, versionId .. " demands its scene through the borrowed host")
      for _, ask in ipairs(worker.asks) do
        Assert.equal(ask.key, SCENE_KEY, versionId .. " demands exactly its launch scene")
        Assert.equal(ask.urgency, "required", versionId .. " demands its scene urgently")
      end
      Assert.isFalse(
        envelope:drawBattle({ graphics = love.graphics, text = text, windows = windows }),
        versionId .. " paints no blank success while pending"
      )
      for _, note in ipairs(host.notifies) do
        Assert.isTrue(note.event ~= "screen-failed", versionId .. " reports no failure while pending")
      end
      revealed = true
      worker.ready = true
      local realRead = view.read
      view.read = function(reader, path)
        if type(path) == "string" and path:sub(-#".bg3.chars") == ".bg3.chars" then
          error("compressed BG3 characters were read synchronously on the gameplay thread: " .. path, 0)
        end
        return realRead(reader, path)
      end
      local entered, enterFailure = pcall(driveToEnter, envelope, port, launchId, versionId)
      view.read = realRead
      assert(entered, enterFailure)
      Assert.equal(
        #constructions,
        1,
        versionId .. " constructs exactly one screen (got " .. tostring(#constructions) .. ")"
      )
      Assert.isTrue(
        type(constructions[1]) == "table"
          and type(constructions[1].manifest) == "table"
          and constructions[1].manifest.verified == true,
        versionId .. " backs its screen with the staged global"
      )
      Assert.isTrue(#demands >= 1, versionId .. " prepares its exact launch demand")
      Assert.deepEqual(demands[1].scenes, { SCENE_KEY }, versionId .. " demands exactly its staged scene")
      local carriesWild = false
      for _, role in ipairs(demands[1].audio.roles) do
        if role == wildRole then
          carriesWild = true
        end
      end
      Assert.isTrue(carriesWild, versionId .. " demands its staged wild music role")
      local portraits = {
        leadBack = stagedPortraitSelector(cacheFs, LEAD_SPECIES, "back"),
        foeFront = stagedPortraitSelector(cacheFs, FOE_SPECIES, "front"),
      }
      driveToCommand(envelope, port, launchId, versionId, portraits)
      local screen = assert(envelope:liveScreen(), versionId .. " keeps its live screen")
      local plan = livePlan(screen, versionId)
      local width, height = canvasSize(plan, versionId)
      Assert.equal(width, 256, versionId .. " keeps the compact canvas width")
      Assert.equal(height, 192, versionId .. " keeps the compact canvas height")
      local frame = assert(plan.panes[1].placement.frame, versionId .. " frames its compact pane")
      local content = assert(plan.content, versionId .. " carries its compact content")
      local canvas = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true }))
      local function render()
        love.graphics.setCanvas(canvas)
        love.graphics.clear(0, 0, 0, 0)
        Assert.isTrue(
          envelope:drawBattle({ graphics = love.graphics, text = text, windows = windows }),
          versionId .. " draws its live battle"
        )
        love.graphics.setCanvas()
        return scope:own(canvas:newImageData())
      end
      settleBattleFrames(versionId, render)
      local firstPixels = render()
      local secondPixels = render()
      Assert.equal(
        imageDataDigest(firstPixels),
        imageDataDigest(secondPixels),
        versionId .. " renders its cold-built frames deterministically"
      )
      local sceneBox = hostRect(frame, content.scene)
      Assert.isTrue(
        countInk(firstPixels, sceneBox) > 20000,
        versionId .. " fills the scene viewport with staged scene ink"
      )
      local promptBox = hostRect(frame, content.prompt.content)
      Assert.isTrue(countInk(firstPixels, promptBox) > 100, versionId .. " prints prompt text ink")
      local cells = assert(content.commands.cells, versionId .. " carries its command cells")
      Assert.equal(#cells, 4, versionId .. " lays out four command cells")
      for _, note in ipairs(host.notifies) do
        Assert.isTrue(note.event ~= "screen-failed", versionId .. " never fails its staged launch")
      end
      love.graphics.setCanvas()
      envelope:dispose()
    end, debug.traceback)
    BattleScreenState.new = realNew
    if not ok then
      error(failure, 0)
    end
  end
end

-- Native frames draw both battler portraits every frame, so a steady
-- command view must draw from the images its settled frame resolved: no
-- later frame decodes or uploads anything. The test settles first because
-- portrait cells land on their own draws, then the counted frame must be
-- silent.
function T.native_steady_frames_reuse_resolved_images(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the production battle coverage needs a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local text, windows = productionDrawServices(scope, cacheFs, versionId)
    -- Real staged pixels draw through the selected session image owner:
    -- one worker and one decoded budget per test, released after the pool.
    local imagesRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
    local images =
      ImageAssetPool.new(cacheFs, { queue = imagesRuntime.preparationQueue, decoded = imagesRuntime.decoded })
    scope:own({
      release = function()
        images:dispose()
      end,
    })
    local envelope = FieldBattlePresentation.new({
      splRandomState = { state = 0 },
      cacheFs = cacheFs,
      graphics = love.graphics,
      windows = windows,
      text = text,
      audio = recordingAudio(),
      measureDisplay = nativeMeasurement,
      derivedAssets = readyLeafHost().derivedAssets,
      imagePool = images,
    })
    scope:own({
      release = function()
        envelope:dispose()
      end,
    })
    local launchId = "battle-native-steady"
    local port = buildPort(envelope, {
      launchId = launchId,
      kind = "wild",
      environment = { sceneKey = SCENE_KEY },
      host = stubHost(),
    })
    driveToEnter(envelope, port, launchId, versionId)
    driveToCommand(envelope, port, launchId, versionId, {
      leadBack = stagedPortraitSelector(cacheFs, LEAD_SPECIES, "back"),
      foeFront = stagedPortraitSelector(cacheFs, FOE_SPECIES, "front"),
    })
    local plan = livePlan(envelope:liveScreen(), versionId)
    Assert.equal(#plan.panes, 2, versionId .. " pairs its native panes")
    local canvas = scope:own(love.graphics.newCanvas(256, 384, { format = "rgba8" }))
    local function render()
      love.graphics.setCanvas(canvas)
      love.graphics.clear(0, 0, 0, 0)
      local drawn = envelope:drawBattle({ graphics = love.graphics, text = text, windows = windows })
      love.graphics.setCanvas()
      Assert.isTrue(drawn, versionId .. " draws its live battle")
    end
    settleBattleFrames(versionId, render)
    local decoded, uploaded = countFrameDraws(render)
    Assert.equal(decoded, 0, versionId .. " decodes no image data on a steady native frame")
    Assert.equal(uploaded, 0, versionId .. " uploads no image on a steady native frame")
  end
end

-- A launch whose staged scene image is missing fails closed with
-- context: entry stays unacknowledged, the screen reports failed with
-- the missing member named, drawing never raises on either graphics
-- boundary, and the envelope drops the launch after notifying the host
-- exactly once. Nothing here reads as ready, and nothing paints a blank
-- success.
function T.missing_scene_image_fails_closed_with_context(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the production battle coverage needs a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs =
      hidingCacheFs(GeneratedCacheFixture.reader(versionId), BattlePresentationCache.sceneImagePath(SAD_SCENE_KEY))
    local envelope = FieldBattlePresentation.new({
      splRandomState = { state = 0 },
      cacheFs = cacheFs,
      graphics = love.graphics,
      windows = recordingWindows(),
      text = recordingText(),
      audio = recordingAudio(),
      measureDisplay = compactMeasurement,
    })
    local launchId = "battle-missing-scene"
    local host = stubHost()
    local port = buildPort(envelope, {
      launchId = launchId,
      kind = "wild",
      environment = { sceneKey = SAD_SCENE_KEY },
      host = host,
    })
    Assert.isFalse(
      port.enter({ launchId = launchId, kind = "wild", encounterPaletteRestoreType = "wild" }),
      versionId .. " leaves its unstaged launch unacknowledged"
    )
    local screen = assert(envelope:liveScreen(), versionId .. " keeps its screen for inspection")
    for _ = 1, 5 do
      screen:updateFixed(TICK)
    end
    Assert.isFalse(
      port.enter({ launchId = launchId, kind = "wild", encounterPaletteRestoreType = "wild" }),
      versionId .. " never acknowledges its unstaged launch"
    )
    local status = screen:status()
    Assert.equal(status.mode, "failed", versionId .. " reports its deterministic failed state")
    local failure = assert(status.error, versionId .. " carries its failure context")
    -- Both the scene record and image paths carry the launch scene
    -- stem, so either missing member names the scene in context.
    Assert.isTrue(
      tostring(failure):find("city-sand-night", 1, true) ~= nil,
      versionId .. " names its missing scene member: " .. tostring(failure)
    )
    Assert.isFalse(port.ready(), versionId .. " never reads ready for its failed launch")
    local canvas = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true }))
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 0)
    screen:draw({ graphics = love.graphics })
    -- The shared recording fake carries the full no-op GPU surface
    -- behind the composed draw, so both boundaries keep the same
    -- failure context instead of failing on different missing methods.
    local recording = FakeGraphics.new({})
    screen:draw({ graphics = recording })
    love.graphics.setCanvas()
    local settled = screen:status()
    Assert.equal(settled.mode, "failed", versionId .. " stays failed across both draw boundaries")
    Assert.equal(settled.error, status.error, versionId .. " keeps its failure context across draws")
    for _ = 1, 60 do
      envelope:updateFixed(TICK)
    end
    local failed = 0
    for _, event in ipairs(host.notifies) do
      if event == "screen-failed" then
        failed = failed + 1
      end
    end
    Assert.equal(failed, 1, versionId .. " notifies its deterministic failure exactly once")
    Assert.isNil(envelope:liveScreen(), versionId .. " drops its failed launch")
    Assert.isFalse(envelope:ownsInput(), versionId .. " releases input with its failed launch")
    envelope:dispose()
  end
end

-- The first battle following settled idle (graphics smoke) reuses the
-- warmed predicted scene without rebuilding its GPU images at entry.
-- Idle rounds adopt the predicted scene through the real pool below
-- foreground urgency, and the following entry acquires no warmed scene,
-- intro, or terrain image. The cold-vs-warm delta is owned cheaply by
-- the synthetic scene-asset suite; this smoke only proves the real
-- staged-pixel wiring on one ready version.
function T.idle_warmup_reuses_staged_scene_on_first_battle_entry(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the warmup battle coverage needs a ready user-owned ROM with a derived cache")
  end
  Assert.isTrue(
    type(FieldBattlePresentation.advanceWarmup) == "function",
    "the battle envelope prewarms the predicted scene during idle field updates"
  )
  local versionId = versions[1]
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local record = BattlePresentationCache.loadScene(cacheFs, SCENE_KEY)
  local warmedPaths = {
    [BattlePresentationCache.sceneImagePath(SCENE_KEY)] = true,
    [record.introLayer.image] = true,
    [record.terrainSprites.player.image] = true,
    [record.terrainSprites.foe.image] = true,
  }
  local warmAsks = {}
  local function readyHost()
    return {
      requestBattleScene = function(sceneKey, urgency)
        warmAsks[#warmAsks + 1] = { key = sceneKey, urgency = urgency }
        return true
      end,
      requestBattlePresentation = function(urgency)
        warmAsks[#warmAsks + 1] = { key = "presentation", urgency = urgency }
        return true
      end,
    }
  end
  local function spyAcquires(images)
    local tokenPaths = {}
    local acquired = {}
    local realRequest = images.request
    function images.request(self, path, sampler, priority)
      local token = realRequest(self, path, sampler, priority)
      tokenPaths[token] = path
      return token
    end
    local realAcquire = images.acquire
    function images.acquire(self, token)
      local lease = realAcquire(self, token)
      acquired[#acquired + 1] = tokenPaths[token]
      return lease
    end
    return acquired
  end
  local text, windows = productionDrawServices(scope, cacheFs, versionId)
  -- Real staged pixels draw through the selected session image owner:
  -- one worker and one decoded budget per test, released after the pool.
  local warmImagesRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
  local warmImages =
    ImageAssetPool.new(cacheFs, { queue = warmImagesRuntime.preparationQueue, decoded = warmImagesRuntime.decoded })
  scope:own({
    release = function()
      warmImages:dispose()
    end,
  })
  local warmEnvelope = FieldBattlePresentation.new({
    splRandomState = { state = 0 },
    cacheFs = cacheFs,
    graphics = love.graphics,
    windows = windows,
    text = text,
    audio = recordingAudio(),
    measureDisplay = compactMeasurement,
    derivedAssets = readyHost(),
    imagePool = warmImages,
  })
  scope:own({
    release = function()
      warmEnvelope:dispose()
    end,
  })
  local acquired = spyAcquires(warmImages)
  local spent = 0
  -- A round with no new adoption is normal while worker decodes are
  -- still pending: yield briefly so asynchronous preparation can
  -- progress. Quiet rounds prove nothing on their own -- a contended
  -- machine can stay quiet far longer than any fixed streak -- so the
  -- loop only stops early once every predicted scene image is adopted
  -- (the entry below proves none of them may be rebuilt). The round cap
  -- is the only failure bound; the author's adoption assertions below
  -- still render the verdict.
  local adoptedPaths = {}
  for _ = 1, 1024 do
    local used, failure = warmEnvelope:advanceWarmup(SCENE_KEY, 1)
    Assert.isNil(failure, versionId .. " warms without failure: " .. tostring(failure))
    if used == true then
      spent = spent + 1
    elseif love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
    for _, path in ipairs(acquired) do
      adoptedPaths[path] = true
    end
    local complete = true
    for path in pairs(warmedPaths) do
      if adoptedPaths[path] ~= true then
        complete = false
        break
      end
    end
    if complete then
      break
    end
  end
  Assert.isTrue(spent >= 1, versionId .. " adopts warmed image pairs during idle")
  for _, ask in ipairs(warmAsks) do
    Assert.equal(ask.urgency, "near", versionId .. " warms its scene below foreground urgency")
  end
  local warmedAdopted = 0
  for _, path in ipairs(acquired) do
    if warmedPaths[path] == true then
      warmedAdopted = warmedAdopted + 1
    end
  end
  Assert.isTrue(warmedAdopted > 0, versionId .. " adopts the predicted scene images through the real pool")
  local enteredAt = #acquired
  local warmPort = buildPort(warmEnvelope, {
    launchId = "battle-warm-entry",
    kind = "wild",
    environment = { sceneKey = SCENE_KEY },
    host = stubHost(),
  })
  driveToEnter(warmEnvelope, warmPort, "battle-warm-entry", versionId)
  for index = enteredAt + 1, #acquired do
    local path = acquired[index]
    Assert.isNil(
      warmedPaths[path] and true or nil,
      versionId .. " rebuilds no warmed scene image at entry: " .. tostring(path)
    )
  end
end

-- The background upload stages the composed raster through the packed RGBA8
-- path: one bulk ImageData from the raster bytes, no per-pixel setPixel, one
-- image per changed raster, and exactly one release on replacement.
function T.background_upload_uses_packed_pixels_without_per_pixel_setpixel()
  local CacheFs = require("libs.storage.src.CacheFs")
  local FakeCache = require("tests.support.FakeCache")
  local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
  local staging = CacheFs.forVersion("probe-background-upload", FakeCache.new())
  local uploads = {}
  local graphics = {}
  function graphics.newImage(data)
    local image = { data = data, released = false }
    function image:setFilter() end
    function image:release()
      image.released = true
    end
    uploads[#uploads + 1] = image
    return image
  end
  local text = {}
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  local envelope = FieldBattlePresentation.new({
    splRandomState = { state = 0 },
    cacheFs = GeneratedCacheFixture.fromCache(staging).reader,
    graphics = graphics,
    windows = {},
    text = text,
    measureDisplay = compactMeasurement,
  })
  local services = envelope:_preparationServices()
  local realNewImageData = love.image.newImageData
  local setPixels = 0
  local bulks = {}
  love.image.newImageData = function(width, height, format, pixels)
    if format == nil then
      local stub = {}
      function stub:setPixel()
        setPixels = setPixels + 1
      end
      return stub
    end
    bulks[#bulks + 1] = { width = width, height = height, format = format, pixels = pixels }
    return realNewImageData(width, height, format, pixels)
  end
  local ok, failure = pcall(function()
    local first = { width = 4, height = 2, pixels = string.rep(string.char(10, 20, 30, 255), 8) }
    local image = services.background(first)
    Assert.equal(setPixels, 0, "the background upload stages no pixel one by one")
    Assert.equal(#bulks, 1, "the first raster uploads once")
    Assert.equal(bulks[1].format, "rgba8", "the background upload stages packed RGBA8 bytes")
    Assert.equal(bulks[1].pixels, first.pixels, "the background upload stages the exact raster bytes")
    Assert.equal(services.background(first), image, "an unchanged raster reuses its image")
    Assert.equal(#bulks, 1, "an unchanged raster uploads nothing")
    local second = { width = 4, height = 2, pixels = string.rep(string.char(40, 50, 60, 255), 8) }
    local replacement = services.background(second)
    Assert.isTrue(replacement ~= image, "a changed raster uploads a new image")
    Assert.equal(setPixels, 0, "the changed raster still stages no pixel one by one")
    Assert.equal(#bulks, 2, "the changed raster uploads exactly once")
    Assert.equal(bulks[2].pixels, second.pixels, "the replacement stages the exact new bytes")
    Assert.isTrue(image.released, "replacement releases its predecessor exactly once")
  end)
  love.image.newImageData = realNewImageData
  envelope:dispose()
  if not ok then
    error(failure, 0)
  end
end

-- Effect textures construct natively from their packed normalized bytes and
-- live in one entry per resource key: a prediction hold and a later
-- occurrence borrow share the same immutable payload and image under distinct
-- lease identities without reading the payload again, a conflicting
-- descriptor never shares the entry, invalid bytes or a failed configuration
-- publish nothing, and the last return forgets the entry and releases its
-- image exactly once.
function T.effect_textures_build_from_packed_bytes_and_share_one_live_entry()
  local BattlePresentationAssets = require("game.hgss.src.battle.BattlePresentationAssets")
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local FakeCache = require("tests.support.FakeCache")
  local Hashing = require("romdump.src.digest.Hashing")
  local cache = CacheFs.forVersion("probe-effect-live-entry", FakeCache.new())
  -- Opaque, zero-alpha with live RGB, partial alpha, and opaque texels.
  local bytes = string.char(255, 0, 0, 255, 10, 20, 30, 0, 40, 80, 120, 128, 0, 255, 0, 255)
  local identity = Hashing.sha1hex(bytes)
  local function writeEffect(key, resources)
    cache:writeLua(BattlePresentationCache.effectPath(key), EffectStagingFixture.effectRecord(key, resources))
    cache:write(BattlePresentationCache.effectMarkerPath(key), "probe-marker")
  end
  writeEffect("SPARK_A", {
    { key = "probe:spark", kind = "texture", payload = "effects/spark.lua", contentIdentity = identity },
    { key = "probe:data", kind = "palette", payload = "effects/data.lua", contentIdentity = identity },
  })
  writeEffect("SPARK_B", {
    { key = "probe:spark", kind = "texture", payload = "effects/spark.lua", contentIdentity = string.rep("0", 40) },
  })
  writeEffect("MIRROR", {
    { key = "probe:mirror", kind = "texture", payload = "effects/mirror.lua", contentIdentity = identity },
  })
  writeEffect("BROKEN", {
    { key = "probe:broken", kind = "texture", payload = "effects/broken.lua", contentIdentity = identity },
  })
  cache:writeLua("effects/spark.lua", { width = 2, height = 2, rgba8888 = bytes })
  cache:writeLua("effects/mirror.lua", {
    width = 2,
    height = 2,
    rgba8888 = bytes,
    sampler = { wrapX = "mirroredrepeat", wrapY = "clamp" },
  })
  cache:writeLua("effects/broken.lua", { width = 2, height = 2, rgba8888 = bytes:sub(1, 12) })
  cache:writeLua("effects/data.lua", { frames = { 1, 2 } })
  local reads, refused = {}, {}
  local reader = setmetatable({}, {
    __index = function(_, name)
      local member = cache[name]
      if type(member) ~= "function" then
        return member
      end
      return function(_, ...)
        return member(cache, ...)
      end
    end,
  })
  function reader.loadLua(_, path)
    reads[path] = (reads[path] or 0) + 1
    assert(not refused[path], "a live effect payload is read again: " .. path)
    return cache:loadLua(path)
  end
  local function openHolder(graphics, launchId)
    local text = {}
    function text.measure(content)
      return { width = 8 * #tostring(content), height = 16 }
    end
    local envelope = FieldBattlePresentation.new({
      splRandomState = { state = 0 },
      cacheFs = reader,
      graphics = graphics,
      windows = {},
      text = text,
      measureDisplay = compactMeasurement,
    })
    local owned = BattlePresentationAssets.new({
      assets = envelope:_preparationServices(),
      launchId = launchId,
      sceneKey = "general/plain/day",
      shadowRegions = {},
    })
    return envelope, owned
  end
  local function loaded(owned, key)
    Assert.equal(owned:demandEffect(key), true, key .. " reads ready")
    return assert(owned:loadEffect(key), key .. " loads")
  end

  local envelope, owned = openHolder(love.graphics, "probe-effect-live-entry")
  local hold = owned:openEffectHold("SPARK_A")
  Assert.equal(owned:advanceEffectHold(hold), true, "the prediction hold becomes usable")
  Assert.equal(reads["effects/spark.lua"], 1, "the hold reads its texture payload once")
  refused["effects/spark.lua"] = true
  local record = loaded(owned, "SPARK_A")
  local held = hold.leases[1]
  local borrow = owned:resolveEffectResource(record, "probe:spark")
  Assert.notNil(borrow, "the occurrence borrows the live texture without reading it again")
  Assert.isTrue(borrow ~= held, "each borrow is its own lease identity")
  Assert.equal(borrow.handle, held.handle, "both borrows share one uploaded image")
  Assert.equal(borrow.rgba8888, bytes, "both borrows share the immutable staged bytes")
  local firstData = owned:resolveEffectResource(record, "probe:data")
  refused["effects/data.lua"] = true
  local secondData = owned:resolveEffectResource(record, "probe:data")
  Assert.notNil(secondData, "a live non-texture record borrows without reading again")
  Assert.isTrue(firstData ~= secondData, "non-texture borrows stay distinct leases")
  Assert.equal(secondData.data, firstData.data, "non-texture borrows share one normalized record")

  local image = borrow.handle
  local minFilter, magFilter = image:getFilter()
  Assert.equal(minFilter, "nearest", "effect textures sample nearest when minified")
  Assert.equal(magFilter, "nearest", "effect textures sample nearest when magnified")
  local wrapX, wrapY = image:getWrap()
  Assert.equal(wrapX, "repeat", "a payload without a sampler keeps the repeat wrap horizontally")
  Assert.equal(wrapY, "repeat", "a payload without a sampler keeps the repeat wrap vertically")
  local canvas = love.graphics.newCanvas(2, 2)
  love.graphics.push("all")
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.setBlendMode("replace", "premultiplied")
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(image, 0, 0)
  love.graphics.pop()
  Assert.equal(canvas:newImageData():getString(), bytes, "the image carries the exact straight RGBA bytes")
  canvas:release()

  local mirror = owned:resolveEffectResource(loaded(owned, "MIRROR"), "probe:mirror")
  local mirrorX, mirrorY = mirror.handle:getWrap()
  Assert.equal(mirrorX, "mirroredrepeat", "the staged sampler mirrors horizontally")
  Assert.equal(mirrorY, "clamp", "the staged sampler clamps vertically")

  local conflict, conflictErr = owned:resolveEffectResource(loaded(owned, "SPARK_B"), "probe:spark")
  Assert.isNil(conflict, "a conflicting descriptor never shares the live image")
  Assert.isTrue(
    tostring(conflictErr):find("conflicts", 1, true) ~= nil,
    "the conflict names itself: " .. tostring(conflictErr)
  )
  Assert.equal(owned:drawable("probe:spark"), image, "the live image stays drawable for its owners")

  local broken, brokenErr = owned:resolveEffectResource(loaded(owned, "BROKEN"), "probe:broken")
  Assert.isNil(broken, "an inexact payload publishes nothing")
  Assert.isTrue(tostring(brokenErr):find("effects/broken.lua", 1, true) ~= nil, "the failure names its path")
  Assert.isNil(owned:drawable("probe:broken"), "no half-created texture is drawable")

  Assert.equal(owned:releaseEffectResource(borrow), true, "the occurrence returns its borrow")
  Assert.equal(borrow.key, "probe:spark", "a returned borrow keeps its identity")
  Assert.isNil(borrow.handle, "a returned borrow drops its image reference")
  Assert.isNil(borrow.rgba8888, "a returned borrow drops its staged bytes")
  Assert.equal(owned:drawable("probe:spark"), image, "the prediction's hold keeps the image live")
  Assert.equal(owned:closeEffectHold(hold), true, "the prediction returns its hold")
  Assert.isNil(owned:drawable("probe:spark"), "the last return forgets the live image")
  Assert.isFalse(image:release(), "the last return already released the live image")
  refused["effects/spark.lua"] = nil
  local again = owned:resolveEffectResource(record, "probe:spark")
  Assert.equal(reads["effects/spark.lua"], 2, "no idle texture survives its last return")
  Assert.isTrue(again.handle ~= image, "a later borrow acquires a fresh image")
  owned:dispose()
  envelope:dispose()

  -- The live entry alone releases its image: a live sibling keeps it, a
  -- refused repeated return releases nothing, the last return releases it
  -- exactly once, and a later disposal never releases it again, while an
  -- outstanding borrow returns through disposal once.
  local counted = {}
  local counting = setmetatable({}, { __index = love.graphics })
  function counting.newImage(data)
    local real = love.graphics.newImage(data)
    local proxy = { releases = 0 }
    function proxy.setFilter(_, min, mag)
      real:setFilter(min, mag)
    end
    function proxy.setWrap(_, x, y)
      real:setWrap(x, y)
    end
    function proxy.release()
      proxy.releases = proxy.releases + 1
      real:release()
    end
    counted[#counted + 1] = proxy
    return proxy
  end
  local countingEnvelope, countingOwned = openHolder(counting, "probe-effect-last-return")
  local countingRecord = loaded(countingOwned, "SPARK_A")
  local first = assert(countingOwned:resolveEffectResource(countingRecord, "probe:spark"))
  local sibling = assert(countingOwned:resolveEffectResource(countingRecord, "probe:spark"))
  Assert.equal(#counted, 1, "sibling borrows share one image")
  Assert.equal(countingOwned:releaseEffectResource(first), true, "the first borrow returns")
  Assert.equal(counted[1].releases, 0, "a live sibling keeps the image")
  Assert.isNil((countingOwned:releaseEffectResource(first)), "a repeated return is refused")
  Assert.equal(counted[1].releases, 0, "a refused return releases nothing")
  Assert.equal(countingOwned:releaseEffectResource(sibling), true, "the last borrow returns")
  Assert.equal(counted[1].releases, 1, "the last return releases the image exactly once")
  assert(countingOwned:resolveEffectResource(countingRecord, "probe:spark"))
  Assert.equal(#counted, 2, "a borrow after the last return uploads a fresh image")
  countingOwned:dispose()
  countingEnvelope:dispose()
  Assert.equal(counted[1].releases, 1, "disposal never releases a returned image again")
  Assert.equal(counted[2].releases, 1, "disposal returns the outstanding borrow's image once")

  -- A created image whose configuration fails is released once and never
  -- published.
  local created = {}
  local failing = setmetatable({}, { __index = love.graphics })
  function failing.newImage(data)
    local real = love.graphics.newImage(data)
    local proxy = { released = 0 }
    function proxy.setFilter() end
    function proxy.setWrap()
      error("probe wrap failure")
    end
    function proxy.release()
      proxy.released = proxy.released + 1
      real:release()
    end
    created[#created + 1] = proxy
    return proxy
  end
  local failingEnvelope, failingOwned = openHolder(failing, "probe-effect-config-failure")
  local failed, failedErr = failingOwned:resolveEffectResource(loaded(failingOwned, "MIRROR"), "probe:mirror")
  Assert.isNil(failed, "a failed configuration publishes no lease")
  Assert.isTrue(tostring(failedErr):find("probe wrap failure", 1, true) ~= nil, "the original cause survives")
  Assert.equal(#created, 1, "exactly one candidate image was created")
  Assert.equal(created[1].released, 1, "the unpublished candidate is released exactly once")
  Assert.isNil(failingOwned:drawable("probe:mirror"), "the failed candidate is never drawable")
  failingOwned:dispose()
  failingEnvelope:dispose()
  Assert.equal(created[1].released, 1, "disposal never releases the candidate again")
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = {
  "battle-presentation:global",
  "battle-scene:general/grass/day",
  "battle-trainer-picture:back-PKMN_TRAINER_ETHAN",
  "battle-ball:POKE_BALL",
  "audio-bank:152",
  "audio-bank:751",
  "field-font:global",
  "field-ui:global",
  "move-icons:global",
  "mon-portrait-page:34",
  "mon-portrait-page:164",
}

return suite
