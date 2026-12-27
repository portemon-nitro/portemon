-- The card game through a presented field boot: a real FieldState at the
-- Goldenrod corner machine opens the card game through its retail script,
-- paints the prepared generated bundle on the GPU, plays a round through
-- physical input edges, settles a live wallet award, returns to the field,
-- and reopens. The headless acceptance journey keeps its own graphics trap;
-- this suite is the presented sibling and never supplies a fake bundle: the
-- derived host only reports ready after the generated card-game artifact
-- itself validates in the selected cache.

local Assert = require("tests.support.Assert")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local GameVersion = require("romdump.src.source.GameVersion")
local RomImporter = require("romdump.src.source.RomImporter")
local VoltorbFlipCache = require("libs.assets.src.VoltorbFlipCache")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")

local T = {}

local FIXED_DT = SourceTick.DT
local GOLDENROD_CORNER = "MAP_GOLDENROD_GAME_CORNER"
local GAME_SCRIPT = "vanilla.hgss.scr_seq.0910.script_000"
local GAME_TILE = { fieldX = 7, fieldZ = 8, facing = "north" }
local START_COINS = 100
local CONFIRM_KEY = "return"
local CANCEL_KEY = "escape"

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  Assert.isTrue(#versions > 0, "a ready ROM-derived cache is required")
  return versions
end

-- ---------------------------------------------------------------------------
-- Presented boot: real FieldState over the selected prepared cache. The
-- derived host wraps the shared presentation fixture host with the one
-- card-game demand: it records every demand and reports ready only when
-- the version-scoped generated artifact validates (marker, manifest, and
-- every referenced image) in the same cache the boot reads.
-- ---------------------------------------------------------------------------

---@class PresentedBoot
---@field state table
---@field runtime table
---@field cacheFs table
---@field gate table

---@param scope table
---@param versionId string
---@param missing boolean start with the demand injected as failing
---@param hideArtifact boolean start with the generated artifact genuinely absent from the read-only cache view
---@return PresentedBoot
local function bootPresented(scope, versionId, missing, hideArtifact)
  local audioOutput = FakeAudioOutput.new()
  local realCacheFs = GeneratedCacheFixture.reader(versionId)
  local gate = { missing = missing, hideArtifact = hideArtifact == true, demands = 0, urgencies = {} }
  -- A read-only view of the prepared cache whose manifest reads report
  -- the artifact absent while gate.hideArtifact stands; every other
  -- read forwards untouched, and the shared cache is never mutated.
  local cacheFs = realCacheFs
  if hideArtifact == true then
    local manifestPath = VoltorbFlipCache.manifestPath()
    cacheFs = setmetatable({
      read = function(_, path)
        if path == manifestPath and gate.hideArtifact then
          return nil
        end
        return realCacheFs:read(path)
      end,
      loadLua = function(_, path)
        if path == manifestPath and gate.hideArtifact then
          return nil
        end
        return realCacheFs:loadLua(path)
      end,
    }, { __index = realCacheFs })
  end
  local assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
  local baseHost = FieldStatePresentationFixture.iconHost()
  local derivedAssets = {}
  for key, value in pairs(baseHost.derivedAssets) do
    derivedAssets[key] = value
  end
  derivedAssets.requestVoltorbFlip = function(urgency)
    gate.demands = gate.demands + 1
    gate.urgencies[#gate.urgencies + 1] = urgency
    if gate.missing then
      gate.lastFailure = "voltorb flip generated artifact is unavailable: prepared receipt is missing"
      return nil, gate.lastFailure
    end
    if not VoltorbFlipCache.isReady(cacheFs) then
      gate.lastFailure = "voltorb flip generated artifact is unavailable: prepared receipt does not validate"
      return nil, gate.lastFailure
    end
    return true
  end
  local game = FinalizedGameFixture.build(versionId, {
    location = { mapSymbol = GOLDENROD_CORNER, fieldX = GAME_TILE.fieldX, fieldZ = GAME_TILE.fieldZ, facing = "north" },
    profile = { coins = START_COINS },
    textFrame = 3,
  })
  local state = FieldState.new(game, {
    audioOutput = { audio = audioOutput.audio, sound = audioOutput.sound },
    derivedAssets = derivedAssets,
    cacheFs = cacheFs,
    assetRuntime = assetRuntime,
  })
  scope:own({
    release = function()
      state:dispose()
    end,
  })
  return {
    state = state,
    runtime = assert(state.runtime),
    cacheFs = cacheFs,
    gate = gate,
  }
end

-- ---------------------------------------------------------------------------
-- Fixed-tick driving through real FieldState input edges and semantic
-- waits on the runtime, script scheduler, and card-game host status.
-- ---------------------------------------------------------------------------

local function step(state)
  state:update(FIXED_DT)
  local runtime = state.runtime
  if runtime ~= nil and runtime.session ~= nil and runtime.session.mapEntryStage == "await_presentation" then
    state:draw()
  end
end

local function diagnostics(state)
  local runtime = state.runtime
  local scheduler = runtime ~= nil and runtime.scripts ~= nil and runtime.scripts.scheduler or nil
  local dialogue = runtime ~= nil and runtime.dialogue ~= nil and runtime.dialogue:status() or nil
  local host = runtime ~= nil and runtime.voltorbFlipScriptHost or nil
  local status = host ~= nil and host:isActive() and host:status() or nil
  local view = status ~= nil and status.view or nil
  return string.format(
    "mapEntry=%s foreground=%s dialogueModal=%s error=%s preparing=%s message=%s focus=%s options=%s",
    tostring(runtime and runtime.session and runtime.session.mapEntryStage),
    tostring(scheduler and scheduler:foregroundScriptId()),
    tostring(dialogue and dialogue.modal),
    tostring(runtime and runtime.errorText),
    tostring(status and status.preparing),
    tostring(view and view.messageId),
    tostring(view and view.focus),
    tostring(view and view.options and table.concat(view.options, ","))
  )
end

local function advanceUntil(state, label, predicate, bound)
  for _ = 1, bound do
    if predicate() then
      return
    end
    step(state)
  end
  if predicate() then
    return
  end
  error("timed out waiting for " .. label .. " (" .. diagnostics(state) .. ")", 0)
end

local function pressKey(state, key)
  state:keypressed(key)
  step(state)
  state:keyreleased(key)
end

local function confirmPress(state)
  pressKey(state, CONFIRM_KEY)
end

local function cancelPress(state)
  pressKey(state, CANCEL_KEY)
end

local function navigatePress(state, key)
  pressKey(state, key)
end

-- Repeats one input edge on a bounded cadence until the semantic
-- predicate holds: panel animations admit no input, so a single edge
-- during the animation would be dropped rather than queued.
local function pressUntil(state, key, label, predicate, bound)
  for tick = 1, bound do
    if predicate() then
      return
    end
    if tick % 20 == 1 then
      pressKey(state, key)
    else
      step(state)
    end
  end
  if predicate() then
    return
  end
  error("timed out pressing toward " .. label .. " (" .. diagnostics(state) .. ")", 0)
end

local function hostOf(state)
  return assert(state.runtime.voltorbFlipScriptHost, "the field runtime owns the card game host")
end

local function hostActive(state)
  return hostOf(state):isActive()
end

local function statusOf(state)
  return assert(hostOf(state):status(), "the active card game host publishes its status")
end

local function viewOf(state)
  local status = statusOf(state)
  return assert(status.view, "the card game status carries its view")
end

local function coinsOf(state)
  local playerData = assert(state.runtime.playerData, "the runtime owns the player data")
  return assert(playerData.profile.coins, "the canonical profile owns its coins")
end

local function scoreOf(state)
  local stats = assert(state.runtime.gameStats, "the field runtime owns its score owner")
  return stats:score()
end

local function foregroundScript(state)
  local scheduler = state.runtime.scripts ~= nil and state.runtime.scripts.scheduler or nil
  return scheduler and scheduler:foregroundScriptId() or nil
end

local function fieldLocked(state)
  local scheduler = state.runtime.scripts ~= nil and state.runtime.scripts.scheduler or nil
  return scheduler ~= nil and scheduler:playerInputOwned() or false
end

local function dialogueModal(state)
  local dialogue = state.runtime.dialogue
  local status = dialogue ~= nil and dialogue:status() or nil
  return status ~= nil and status.modal == true
end

local function pinnedBytes(state)
  local pool = assert(state.runtime.imageAssets, "the presented runtime owns the shared image owner")
  return pool:stats().pinnedBytes
end

-- Per-path outstanding lease counts over the shared image pool: a
-- leaked borrow on a shared path (the dialogue cursor atlas is the
-- standing example) changes its path count even when the pooled byte
-- total cannot move. Legitimate field pins land once and then hold
-- steady across identical open/close cycles at the same field state;
-- a per-open leak grows the count on every cycle.
---@param state table
---@return table<string, integer> leases outstanding lease count by pool key
local function leaseSnapshot(state)
  local pool = assert(state.runtime.imageAssets, "the presented runtime owns the shared image owner")
  local byKey = assert(pool._images and pool._images._byKey, "the image pool exposes its resident entries")
  local snapshot = {}
  for key, entry in pairs(byKey) do
    if entry.leases > 0 then
      snapshot[key] = entry.leases
    end
  end
  return snapshot
end

---@param a table<string, integer>
---@param b table<string, integer>
---@return boolean equal
local function snapshotsEqual(a, b)
  for key, count in pairs(a) do
    if b[key] ~= count then
      return false
    end
  end
  for key in pairs(b) do
    if a[key] == nil then
      return false
    end
  end
  return true
end

local function waitForFieldEntry(state)
  advanceUntil(state, "field entry", function()
    return state.runtime.session.mapEntryStage == nil
  end, 600)
  local player = assert(state.runtime.player)
  Assert.deepEqual(
    { player.fieldX, player.fieldZ, player.facing },
    { GAME_TILE.fieldX, GAME_TILE.fieldZ, GAME_TILE.facing },
    "the player stands at the machine tile facing it"
  )
  Assert.equal(state.runtime.runtimeMap.mapSymbol, GOLDENROD_CORNER, "the boot presents the Goldenrod corner")
end

-- Presses the machine through the real facing interaction, then dismisses
-- the retail script dialogue until the card-game host owns the modal.
local function openCardGame(state, label)
  confirmPress(state)
  advanceUntil(state, label .. ": the corner script answers", function()
    return foregroundScript(state) == GAME_SCRIPT
  end, 480)
  for _ = 1, 4800 do
    if hostActive(state) then
      Assert.equal(foregroundScript(state), GAME_SCRIPT, label .. ": the corner script owns the open")
      return hostOf(state)
    end
    Assert.isNil(state.runtime.errorText, label .. ": no field fault before the open: " .. diagnostics(state))
    if dialogueModal(state) then
      confirmPress(state)
    else
      step(state)
    end
  end
  error(label .. ": the corner script never opened the card game (" .. diagnostics(state) .. ")", 0)
end

local function waitReady(state, label)
  advanceUntil(state, label, function()
    if not hostActive(state) then
      return false
    end
    local status = hostOf(state):status()
    return status ~= nil
      and status.preparing ~= true
      and status.preparationError == nil
      and type(status.assets) == "table"
      and type(status.view) == "table"
      and status.view.messageId ~= nil
  end, 9600)
  return statusOf(state)
end

local function optionsEqual(view, expected)
  if type(view.options) ~= "table" or #view.options ~= #expected then
    return false
  end
  for index, value in ipairs(expected) do
    if view.options[index] ~= value then
      return false
    end
  end
  return true
end

local function waitMainMenu(state, label)
  advanceUntil(state, label, function()
    if not hostActive(state) then
      return false
    end
    local status = statusOf(state)
    local view = viewOf(state)
    return optionsEqual(view, { 17, 18, 19 }) and (status.brightness == nil or status.brightness == 0)
  end, 9600)
end

local function boardReady(view)
  if type(view.focus) ~= "number" or view.prompt ~= nil then
    return false
  end
  local message = view.messageId
  if
    message == 29
    or message == 30
    or message == 31
    or message == 32
    or message == 40
    or message == 41
    or message == 42
    or message == 43
  then
    return false
  end
  return true
end

local function settleBoard(state, label)
  for tick = 1, 2400 do
    local view = viewOf(state)
    if boardReady(view) or (type(view.options) == "table" and #view.options > 0) then
      return view
    end
    if tick % 12 == 0 then
      confirmPress(state)
    else
      step(state)
    end
  end
  error(label .. " (" .. diagnostics(state) .. ")", 0)
end

local function enterBoard(state, label)
  waitMainMenu(state, label .. ": the main menu opens")
  confirmPress(state)
  advanceUntil(state, label .. ": play opens the board", function()
    local view = viewOf(state)
    return view.focus == 0 and type(view.cards) == "table" and view.messageId ~= 15
  end, 4800)
  return viewOf(state)
end

-- Moves board focus along the source focus graph with real direction
-- edges: down wraps within the column and right passes the side controls
-- before returning to the first column of the same row.
local function moveFocus(state, cardId)
  local view = viewOf(state)
  Assert.isTrue(type(view.focus) == "number", "board focus rests on a card before moving")
  local current = view.focus
  local targetRow, targetCol = math.floor(cardId / 5), cardId % 5
  local currentRow, currentCol = math.floor(current / 5), current % 5
  for _ = 1, (targetRow - currentRow) % 5 do
    navigatePress(state, "down")
  end
  local rights
  if targetCol >= currentCol then
    rights = targetCol - currentCol
  else
    rights = (5 - currentCol) + 1 + targetCol
  end
  for _ = 1, rights do
    navigatePress(state, "right")
  end
  advanceUntil(state, "board focus reaches card " .. cardId, function()
    return viewOf(state).focus == cardId
  end, 480)
end

local function optionsOf(view)
  return type(view.options) == "table" and view.options or {}
end

local function payoutOf(view)
  local payout, any = 1, false
  for cardId = 0, 24 do
    local card = view.cards[cardId + 1]
    if card ~= nil and card.flipped == true then
      any = true
      payout = payout * assert(card.face, "a flipped card shows its face")
    end
  end
  return any and payout or 0
end

local function flipCard(state, cardId)
  local before = viewOf(state)
  for other = 0, 24 do
    local card = before.cards[other + 1]
    if card ~= nil and card.flipped ~= true then
      Assert.isNil(card.face, "no hidden face leaks into the board view before a flip")
    end
  end
  local payoutBefore = payoutOf(before)
  moveFocus(state, cardId)
  confirmPress(state)
  local seenFace = nil
  for tick = 1, 4800 do
    local view = viewOf(state)
    local seen = view.cards ~= nil and view.cards[cardId + 1] or nil
    if seen ~= nil and seen.face ~= nil then
      seenFace = seen.face
    end
    local settled = boardReady(view) or (type(view.options) == "table" and #view.options > 0)
    if settled and (seenFace ~= nil or (seen ~= nil and seen.flipped == true) or #optionsOf(view) > 0) then
      local face = (seen ~= nil and seen.face) or seenFace
      local lost = face == 0
      if not lost then
        Assert.isTrue(type(face) == "number" and face >= 1 and face <= 3, "a safe flip settles on a one, two, or three")
      end
      return { face = face, lost = lost, payoutBefore = payoutBefore }
    end
    -- A press during a panel animation is dropped, never queued, so
    -- retry the flip edge until the card actually turns; presses
    -- during the turn itself are locked out by the workflow.
    if tick % 20 == 0 and seenFace == nil and (seen == nil or seen.flipped ~= true) then
      confirmPress(state)
    elseif tick % 12 == 0 and seenFace ~= nil then
      confirmPress(state)
    else
      step(state)
    end
  end
  error("card " .. cardId .. " never settles (" .. diagnostics(state) .. ")", 0)
end

-- Closes the application from its main menu and lets the corner script
-- restore the field itself.
local function closeFromMenu(state, label)
  for _ = 1, 4800 do
    if not hostActive(state) then
      break
    end
    local status = statusOf(state)
    local view = viewOf(state)
    if
      (type(view.options) == "table" and #view.options > 0) and (status.brightness == nil or status.brightness == 0)
    then
      break
    end
    if view.printerWaiting == true then
      confirmPress(state)
    else
      step(state)
    end
  end
  Assert.isTrue(hostActive(state), label .. ": the menu is presented before quitting")
  cancelPress(state)
  for _ = 1, 9600 do
    if not hostActive(state) and foregroundScript(state) ~= GAME_SCRIPT and not fieldLocked(state) then
      if not dialogueModal(state) then
        return
      end
    end
    Assert.isNil(state.runtime.errorText, label .. ": the corner script faults: " .. diagnostics(state))
    if dialogueModal(state) then
      confirmPress(state)
    else
      step(state)
    end
  end
  error(label .. ": the corner script never returned the field (" .. diagnostics(state) .. ")", 0)
end

-- ---------------------------------------------------------------------------
-- GPU capture and source-pixel comparison. Captures draw the real state
-- into an owned canvas; steady-draw counters prove the draw itself admits
-- no images and reads no generated files.
-- ---------------------------------------------------------------------------

---@class CaptureRig
---@field canvas table
---@field counting boolean
---@field imageAcquisitions integer
---@field cacheReads integer
---@field restore fun()

---@param scope table
---@param state table
---@return CaptureRig
local function installCaptureRig(scope, state)
  local graphics = love.graphics
  local width, height = graphics.getDimensions()
  local canvas = scope:own(graphics.newCanvas(width, height))
  local rig = { canvas = canvas, counting = false, imageAcquisitions = 0, cacheReads = 0 }
  local originalNewImage = graphics.newImage
  local cacheFs = assert(state.presentationResources.cacheFs, "field presentation owns the cache filesystem")
  local originalRead = cacheFs.read
  graphics.newImage = function(...)
    if rig.counting then
      rig.imageAcquisitions = rig.imageAcquisitions + 1
    end
    return originalNewImage(...)
  end
  cacheFs.read = function(self, ...)
    if rig.counting then
      rig.cacheReads = rig.cacheReads + 1
    end
    return originalRead(self, ...)
  end
  rig.restore = function()
    graphics.newImage = originalNewImage
    cacheFs.read = originalRead
  end
  rig.capture = function()
    rig.counting = true
    graphics.setCanvas(canvas)
    graphics.clear(0, 0, 0, 0)
    local ok, err = pcall(state.draw, state)
    graphics.setCanvas()
    rig.counting = false
    if not ok then
      error(err, 0)
    end
    return scope:own(canvas:newImageData())
  end
  return rig
end

---@param state table
---@param paneId string
---@return table placement
local function panePlacement(state, paneId)
  local status = statusOf(state)
  local plan = assert(status.presentation, "the card game publishes its plan")
  for _, pane in ipairs(plan.panes or {}) do
    if pane.id == paneId then
      return assert(pane.placement, "the card game pane carries its placement")
    end
  end
  error("the card game plan places no " .. paneId .. " pane", 0)
end

local function hostPoint(placement, nativeX, nativeY)
  local origin = placement.origin or placement.frame
  local scale = assert(placement.scale)
  return math.floor(origin.x + (nativeX + 0.5) * scale), math.floor(origin.y + (nativeY + 0.5) * scale)
end

local function regionChanged(first, second, placement, logical)
  local scale = assert(placement.scale)
  local origin = placement.origin or placement.frame
  local left = math.floor(origin.x + logical.x * scale)
  local top = math.floor(origin.y + logical.y * scale)
  local right = math.ceil(origin.x + (logical.x + logical.width) * scale)
  local bottom = math.ceil(origin.y + (logical.y + logical.height) * scale)
  local width, height = first:getDimensions()
  left, top = math.max(left, 0), math.max(top, 0)
  right, bottom = math.min(right, width), math.min(height, height)
  for y = top, bottom - 1 do
    for x = left, right - 1 do
      local r1, g1, b1, a1 = first:getPixel(x, y)
      local r2, g2, b2, a2 = second:getPixel(x, y)
      if r1 ~= r2 or g1 ~= g2 or b1 ~= b2 or a1 ~= a2 then
        return true
      end
    end
  end
  return false
end

local function nonClearPixels(image, placement, logical)
  local scale = assert(placement.scale)
  local origin = placement.origin or placement.frame
  local left = math.floor(origin.x + logical.x * scale)
  local top = math.floor(origin.y + logical.y * scale)
  local right = math.ceil(origin.x + (logical.x + logical.width) * scale)
  local bottom = math.ceil(origin.y + (logical.y + logical.height) * scale)
  local width, height = image:getDimensions()
  local count = 0
  for y = math.max(top, 0), math.min(bottom, height) - 1 do
    for x = math.max(left, 0), math.min(right, width) - 1 do
      local red, green, blue, alpha = image:getPixel(x, y)
      if alpha > 0.05 and (red > 0.02 or green > 0.02 or blue > 0.02) then
        count = count + 1
      end
    end
  end
  return count
end

---@param cacheFs table
---@param path string
---@return table imageData
local function sourceImage(cacheFs, path)
  local bytes = assert(cacheFs:read(path), "the prepared source image exists: " .. path)
  return ImageDerivative.imageDataFromBytes(bytes, path)
end

-- Compares one native placement rectangle of the capture against the
-- independently loaded source image rectangle: every opaque source pixel
-- must land on the same canvas colour (within filtering tolerance).
local function assertSourceRegionMatches(image, placement, nativeX, nativeY, source, sourceX, sourceY, w, h, label)
  local width, height = image:getDimensions()
  local opaque, matching = 0, 0
  for dy = 0, h - 1 do
    for dx = 0, w - 1 do
      local sr, sg, sb, sa = source:getPixel(sourceX + dx, sourceY + dy)
      if sa > 0.95 then
        opaque = opaque + 1
        local hx, hy = hostPoint(placement, nativeX + dx, nativeY + dy)
        if hx >= 0 and hy >= 0 and hx < width and hy < height then
          local ar, ag, ab = image:getPixel(hx, hy)
          if math.abs(ar - sr) <= 0.05 and math.abs(ag - sg) <= 0.05 and math.abs(ab - sb) <= 0.05 then
            matching = matching + 1
          end
        end
      end
    end
  end
  Assert.isTrue(opaque > 0, label .. ": the source rectangle carries opaque pixels")
  Assert.isTrue(
    matching >= opaque * 0.7,
    label
      .. ": the presented pixels match the source rectangle ("
      .. matching
      .. "/"
      .. opaque
      .. " opaque pixels match)"
  )
end

---@param cacheFs table
---@param manifest table
---@param image table capture
---@param state table
---@param total integer wallet balance the digits must show
---@param payout integer remaining payout the digits must show
local function assertCoinDigits(cacheFs, manifest, image, state, total, payout)
  local placement = panePlacement(state, "information")
  local function assertCount(value, tileY, label)
    for position = 0, 4 do
      local digit = math.floor(value / (10 ^ (4 - position))) % 10
      local record = assert(manifest.coinDigits[digit], "the manifest carries coin digit " .. digit)
      local source = sourceImage(cacheFs, record.path)
      assertSourceRegionMatches(
        image,
        placement,
        (21 + 2 * position) * 8,
        tileY * 8,
        source,
        0,
        0,
        record.width,
        record.height,
        label .. " digit position " .. position
      )
      source:release()
    end
  end
  assertCount(total, 14, "wallet")
  assertCount(payout, 19, "payout")
end

-- ---------------------------------------------------------------------------
-- The presented journey.
-- ---------------------------------------------------------------------------

local function verifyJourney(scope, versionId)
  local boot = bootPresented(scope, versionId, false)
  local state = boot.state
  local runtime = boot.runtime
  local cacheFs = boot.cacheFs
  local rig
  local ok, err = xpcall(function()
    waitForFieldEntry(state)
    local bag = assert(runtime.bagService, "the field runtime owns the live Bag")
    Assert.isTrue(bag:add("COIN_CASE", 1), "the scenario seeds the Coin Case through the Bag service")
    Assert.equal(boot.gate.demands, 0, "nothing is demanded before the machine is used")
    rig = installCaptureRig(scope, state)
    local baselinePinned = pinnedBytes(state)

    openCardGame(state, "the Goldenrod machine opens the card game")
    local ready = waitReady(state, "the presented card game becomes ready")
    Assert.isTrue(boot.gate.demands >= 1, "the open demands the card game preparation")
    for _, urgency in ipairs(boot.gate.urgencies) do
      Assert.equal(urgency, "required", "the preparation demand is the required urgency")
    end
    Assert.isTrue(pinnedBytes(state) > baselinePinned, "the open pins its prepared images")
    local firstAssets = assert(ready.assets, "the ready bundle commits")

    -- Main menu frame: both panes paint real generated pixels.
    waitMainMenu(state, "the presented main menu opens")
    local menuPlacementBoard = panePlacement(state, "controls")
    local menuPlacementInfo = panePlacement(state, "information")
    local menuFrame = rig.capture()
    Assert.isTrue(
      nonClearPixels(menuFrame, menuPlacementBoard, { x = 0, y = 0, width = 256, height = 192 }) > 1000,
      "the board pane paints generated pixels at the main menu"
    )
    Assert.isTrue(
      nonClearPixels(menuFrame, menuPlacementInfo, { x = 0, y = 0, width = 256, height = 192 }) > 1000,
      "the information pane paints generated pixels at the main menu"
    )

    -- Game Info tutorial: the waiting page shows the prepared continuation
    -- cursor at each source phase, then clears on acknowledgment.
    navigatePress(state, "down")
    advanceUntil(state, "the Game Info row is focused", function()
      return viewOf(state).menuCursor == 1
    end, 480)
    confirmPress(state)
    advanceUntil(state, "the Game Info list opens", function()
      return optionsEqual(viewOf(state), { 21, 22, 23, 24 })
    end, 9600)
    confirmPress(state)
    advanceUntil(state, "the first tutorial page reaches its break", function()
      local view = viewOf(state)
      return view.messageId == 25 and view.printerWaiting == true
    end, 9600)

    local uiManifest = assert(cacheFs:loadLua(FieldUiAssetCache.manifestPath()), "the field UI manifest loads")
    local cursorSpec = assert(uiManifest.dialogueFrames.continueCursor, "the source cursor specification exists")
    local cursorAsset = assert(uiManifest.assets[cursorSpec.asset], "the source cursor asset exists")
    local cursorSource = sourceImage(cacheFs, cursorAsset.image)
    scope:own(cursorSource)
    local waitingCaptures = {}
    for _, targetTick in ipairs({ 0, 9, 18, 27 }) do
      advanceUntil(state, "the tutorial wait reaches tick " .. targetTick, function()
        local view = viewOf(state)
        return view.printerWaiting == true and view.printerWaitTicks == targetTick
      end, 480)
      local view = viewOf(state)
      local style = assert(view.frameIndex, "the view carries the selected frame style")
      Assert.equal(style, 3, "the scenario selects a nonzero frame style")
      local ticksPerPhase = assert(cursorSpec.framePrinterTicks)
      local phase = cursorSpec.cycle[math.floor(targetTick / ticksPerPhase) % #cursorSpec.cycle + 1]
      local rect = assert(cursorSpec.styles[style].phases[phase], "the selected style carries the phase")
      local frame = rig.capture()
      waitingCaptures[targetTick] = frame
      assertSourceRegionMatches(
        frame,
        panePlacement(state, "controls"),
        cursorSpec.placement.x,
        cursorSpec.placement.y,
        cursorSource,
        rect.x,
        rect.y,
        rect.width,
        rect.height,
        "continuation cursor at wait tick " .. targetTick
      )
    end
    Assert.isTrue(
      regionChanged(
        waitingCaptures[0],
        waitingCaptures[9],
        panePlacement(state, "controls"),
        {
          x = cursorSpec.placement.x,
          y = cursorSpec.placement.y,
          width = cursorSpec.placement.width,
          height = cursorSpec.placement.height,
        }
      ),
      "the continuation cursor changes pixels between source phases"
    )
    confirmPress(state)
    advanceUntil(state, "acknowledging the break ends the wait", function()
      return viewOf(state).printerWaiting ~= true
    end, 480)
    local afterAck = rig.capture()
    Assert.isTrue(
      regionChanged(
        waitingCaptures[27],
        afterAck,
        panePlacement(state, "controls"),
        {
          x = cursorSpec.placement.x,
          y = cursorSpec.placement.y,
          width = cursorSpec.placement.width,
          height = cursorSpec.placement.height,
        }
      ),
      "the continuation cursor is gone after acknowledgment"
    )
    cursorSource:release()

    -- Finish the tutorial back to the Game Info list, then the main menu.
    for _ = 1, 9600 do
      local view = viewOf(state)
      if optionsEqual(view, { 21, 22, 23, 24 }) then
        break
      end
      if view.printerWaiting == true then
        confirmPress(state)
      else
        step(state)
      end
    end
    Assert.isTrue(optionsEqual(viewOf(state), { 21, 22, 23, 24 }), "the finished tutorial returns to Game Info")
    cancelPress(state)
    waitMainMenu(state, "Game Info cancellation returns to the main menu")

    -- Board entry: the dealt card backs paint the generated back art.
    local manifest = VoltorbFlipCache.loadManifest(cacheFs)
    enterBoard(state, "the presented board")
    advanceUntil(state, "the dealt cards settle on their backs", function()
      local view = viewOf(state)
      return view.cards ~= nil and view.cards[1] ~= nil and view.cards[1].art == "back" and view.dimMain == 0
    end, 4800)
    local boardPlacement = panePlacement(state, "controls")
    local boardFrame = rig.capture()
    Assert.isTrue(
      nonClearPixels(boardFrame, boardPlacement, { x = 0, y = 0, width = 256, height = 192 }) > 1000,
      "the board pane paints the dealt board"
    )
    local backSource = sourceImage(cacheFs, manifest.cards.shared.back.path)
    assertSourceRegionMatches(boardFrame, boardPlacement, 8, 8, backSource, 0, 0, 24, 24, "the first card back")
    backSource:release()
    local memoFrame = assert(manifest.animations.main[5].frames[1], "the memo plate frame exists")
    local quitFrame = assert(manifest.animations.main[2].frames[1], "the quit plate frame exists")
    local cursorFrame = assert(manifest.animations.cursor[2][18].frames[1], "the board cursor frame exists")
    local memoPlateSource = sourceImage(cacheFs, memoFrame.path)
    local quitPlateSource = sourceImage(cacheFs, quitFrame.path)
    local cursorSource = sourceImage(cacheFs, cursorFrame.path)
    assertSourceRegionMatches(
      boardFrame,
      boardPlacement,
      192,
      8,
      memoPlateSource,
      0,
      0,
      64,
      24,
      "the memo button plate top at 192,8"
    )
    assertSourceRegionMatches(
      boardFrame,
      boardPlacement,
      192,
      160,
      quitPlateSource,
      0,
      0,
      64,
      8,
      "the quit button plate top at 192,160"
    )
    assertSourceRegionMatches(
      boardFrame,
      boardPlacement,
      0,
      0,
      cursorSource,
      0,
      0,
      cursorFrame.width,
      cursorFrame.height,
      "the board cursor around card 0"
    )
    memoPlateSource:release()
    quitPlateSource:release()
    cursorSource:release()

    -- Memo: open the panel, mark the first card, and close it again,
    -- entirely through board input.
    for _ = 1, 8 do
      if viewOf(state).focus == "memo" then
        break
      end
      navigatePress(state, "right")
      advanceUntil(state, "focus moves toward the memo plate", function()
        return viewOf(state).focus == "memo" or type(viewOf(state).focus) == "number"
      end, 480)
    end
    Assert.equal(viewOf(state).focus, "memo", "the memo plate takes focus")
    confirmPress(state)
    advanceUntil(state, "the memo panel opens into its selector", function()
      local view = viewOf(state)
      return view.memoOpen == true and view.memoFocused == true and view.memoPending ~= true
    end, 4800)
    -- Sync the selector focus through real navigation (right to the
    -- next flag, left back to the voltorb flag) before confirming.
    pressUntil(state, "right", "the selector steps to the next flag", function()
      return viewOf(state).memoIndex == 1
    end, 4800)
    pressUntil(state, "left", "the selector returns to the voltorb flag", function()
      return viewOf(state).memoIndex == 0
    end, 4800)
    local beforeMark = rig.capture()
    pressUntil(state, CONFIRM_KEY, "the memo mark lands on the first card", function()
      local view = viewOf(state)
      return view.cards[1].memo ~= nil and view.cards[1].memo.voltorb == true
    end, 4800)
    local afterMark = rig.capture()
    local memoSource = sourceImage(cacheFs, manifest.memo.voltorb.path)
    assertSourceRegionMatches(afterMark, boardPlacement, 8, 8, memoSource, 0, 0, 8, 8, "the memo mark")
    memoSource:release()
    Assert.isTrue(
      regionChanged(beforeMark, afterMark, boardPlacement, { x = 8, y = 8, width = 8, height = 8 }),
      "the memo mark changes the card pixels"
    )
    cancelPress(state)
    advanceUntil(state, "leaving the selector returns to the card", function()
      local view = viewOf(state)
      local exitSprite = type(view.sprites) == "table" and view.sprites.exitSprite or nil
      return view.memoFocused ~= true
        and type(view.focus) == "number"
        and not (type(exitSprite) == "table" and exitSprite.seq == 17)
    end, 4800)
    cancelPress(state)
    advanceUntil(state, "the memo panel closes", function()
      return viewOf(state).memoOpen ~= true
    end, 4800)

    -- Play bounded legitimate rounds until a safe quit carries a payout
    -- worth observing tick by tick. A loss settles to the menu and the
    -- next deal starts inside the same open.
    local unflippedAtQuit = {}
    local earned = nil
    for _round = 1, 40 do
      Assert.isTrue(type(viewOf(state).focus) == "number", "each round starts from a focused card")
      local lost = false
      for cardId = 0, 24 do
        local view = viewOf(state)
        if view.cards[cardId + 1].flipped == true then
          if payoutOf(view) >= 4 then
            break
          end
        else
          local outcome = flipCard(state, cardId)
          if outcome.lost then
            lost = true
            break
          end
          advanceUntil(state, "the flip effect finishes before the card front is compared", function()
            local sprites = type(viewOf(state).sprites) == "table" and viewOf(state).sprites or nil
            local effect = sprites ~= nil and sprites.flipEffect or nil
            if type(effect) ~= "table" then
              return true
            end
            local sequence = manifest.animations.main[effect.seq]
            if type(sequence) ~= "table" then
              return true
            end
            local total = 0
            for _, frame in ipairs(sequence.frames) do
              total = total + (frame.duration or 1)
            end
            return (effect.ticks or 0) >= total
          end, 480)
          local settled = viewOf(state)
          local frontSource = sourceImage(cacheFs, manifest.cards.faces[outcome.face].front.path)
          assertSourceRegionMatches(
            rig.capture(),
            panePlacement(state, "controls"),
            8 + 32 * (cardId % 5),
            8 + 32 * math.floor(cardId / 5),
            frontSource,
            0,
            0,
            24,
            24,
            "the flipped card front"
          )
          frontSource:release()
          if payoutOf(settled) >= 4 then
            break
          end
        end
      end
      if lost then
        settleBoard(state, "the lost round settles")
        if optionsEqual(viewOf(state), { 17, 18, 19 }) then
          enterBoard(state, "the next deal")
        end
      else
        earned = payoutOf(viewOf(state))
        Assert.isTrue(earned >= 4, "the quit carries a multi-coin payout to observe")
        for cardId = 0, 24 do
          if viewOf(state).cards[cardId + 1].flipped ~= true then
            unflippedAtQuit[#unflippedAtQuit + 1] = cardId
          end
        end
        break
      end
    end
    Assert.notNil(earned, "a safe quit with a positive payout is reached within the bounded rounds")

    -- Quit: acknowledge the confirmation message, accept the prompt, then
    -- step the award without a skip press so every granted coin lands on
    -- its own tick beside the live wallet.
    local coinsAtQuit = coinsOf(state)
    Assert.equal(coinsAtQuit, START_COINS, "no coins move before the award")
    cancelPress(state)
    for _ = 1, 9600 do
      local view = viewOf(state)
      if view.prompt ~= nil then
        break
      end
      if view.printerWaiting == true then
        confirmPress(state)
      else
        step(state)
      end
    end
    Assert.notNil(viewOf(state).prompt, "the quit confirmation prompt opens")
    confirmPress(state)

    local awardSamples = {}
    local revealCapture = nil
    local lastBalance = coinsAtQuit
    for tick = 1, 9600 do
      step(state)
      local view = viewOf(state)
      local balance = coinsOf(state)
      local granting = view.earnedDisplay ~= nil and type(view.payoutDisplay) == "number" and view.payoutDisplay > 0
      if balance ~= lastBalance then
        -- A balance change is a granted award tick: the projected
        -- wallet equals the live profile and the projected remainder
        -- has retired exactly the granted coins.
        Assert.equal(balance - lastBalance, 1, "each granting tick credits exactly one coin (no skip)")
        Assert.equal(view.totalDisplay, balance, "the displayed wallet equals the live profile coins")
        Assert.equal(
          view.payoutDisplay + (balance - coinsAtQuit),
          earned,
          "the displayed remainder retires exactly one coin per granted tick"
        )
        awardSamples[#awardSamples + 1] = {
          balance = balance,
          remaining = view.payoutDisplay,
          image = rig.capture(),
        }
        lastBalance = balance
      end
      if revealCapture == nil and view.earnedDisplay == 0 and balance == coinsAtQuit + earned then
        for _, cardId in ipairs(unflippedAtQuit) do
          local card = view.cards ~= nil and view.cards[cardId + 1] or nil
          if card ~= nil and card.art == "front" and type(card.face) == "number" then
            revealCapture = { image = rig.capture(), cardId = cardId, face = card.face }
            break
          end
        end
      end
      if optionsEqual(view, { 17, 18, 19 }) then
        break
      end
      -- No press while a grant is pending: a fresh key would latch the
      -- award skip and hide the live per-tick grants this journey
      -- exists to observe.
      if not granting and tick % 12 == 0 and (view.printerWaiting == true or view.advanceActive == true) then
        confirmPress(state)
      end
    end
    Assert.isTrue(optionsEqual(viewOf(state), { 17, 18, 19 }), "the awarded round settles back to the main menu")
    Assert.equal(coinsOf(state), coinsAtQuit + earned, "the wallet keeps exactly the earned payout")
    Assert.isTrue(#awardSamples >= 4, "the award grants across distinct observed ticks")
    for index = 2, #awardSamples do
      Assert.equal(
        awardSamples[index].balance - awardSamples[index - 1].balance,
        1,
        "each observed award tick grants exactly one coin (no skip)"
      )
      Assert.isTrue(
        regionChanged(
          awardSamples[index - 1].image,
          awardSamples[index].image,
          panePlacement(state, "information"),
          { x = 168, y = 112, width = 80, height = 32 }
        ),
        "the rendered wallet digits change with each granted coin"
      )
    end
    for _, sample in ipairs(awardSamples) do
      assertCoinDigits(cacheFs, manifest, sample.image, state, sample.balance, sample.remaining)
    end
    Assert.notNil(revealCapture, "the terminal reveal shows an unflipped card front")
    local reveal = assert(revealCapture)
    local revealSource = sourceImage(cacheFs, manifest.cards.faces[reveal.face].front.path)
    assertSourceRegionMatches(
      reveal.image,
      panePlacement(state, "controls"),
      8 + 32 * (reveal.cardId % 5),
      8 + 32 * math.floor(reveal.cardId / 5),
      revealSource,
      0,
      0,
      24,
      24,
      "the reveal shows the hidden card front"
    )
    revealSource:release()

    -- Return to the field, then reopen through the machine with a fresh
    -- lease and close again with the pool interest back at its baseline.
    local pinnedAtMenu = pinnedBytes(state)
    closeFromMenu(state, "the presented quit returns to the field")
    Assert.isTrue(pinnedBytes(state) < pinnedAtMenu, "closing releases the per-open image interest")
    -- The stable field baseline: the same machine tile after the
    -- script dialogue has presented once, so legitimate field-owned
    -- pins (the dialogue cursor) are already counted here. Lease
    -- counts per path, not byte totals: a shared-path leak moves a
    -- count without moving the pooled bytes.
    local stableBaseline = leaseSnapshot(state)
    local voltorbResources =
      assert(state.presentationResources.voltorbFlipResources, "the field owns the card game preparation leaf")
    Assert.isNil(voltorbResources._lease, "the per-open lease is released at close")
    Assert.isFalse(hostActive(state), "the host released its child at close")
    Assert.equal(scoreOf(state), 1, "the opened application awards its score exactly once")
    local demandsBeforeReopen = boot.gate.demands
    local reopened = openCardGame(state, "the machine reopens the presented card game")
    local reopenedReady = waitReady(state, "the reopened card game becomes ready")
    Assert.isTrue(boot.gate.demands > demandsBeforeReopen, "the reopen demands preparation again")
    Assert.isTrue(reopenedReady.assets ~= firstAssets, "the reopen commits a fresh bundle")
    Assert.equal(reopened, hostOf(state), "the reopened host owns the modal")
    local reopenFrame = rig.capture()
    Assert.isTrue(
      nonClearPixels(reopenFrame, panePlacement(state, "controls"), { x = 0, y = 0, width = 256, height = 192 }) > 1000,
      "the reopened application paints generated pixels"
    )
    waitMainMenu(state, "the reopened main menu opens")
    closeFromMenu(state, "the reopened application returns")
    Assert.isTrue(
      snapshotsEqual(leaseSnapshot(state), stableBaseline),
      "the reopened lease returns every path lease count to its stable field baseline"
    )
    Assert.isNil(voltorbResources._lease, "the reopened per-open lease is released at close")
    Assert.equal(scoreOf(state), 2, "the reopen awards its score once more")
    Assert.deepEqual(
      { state.runtime.player.fieldX, state.runtime.player.fieldZ },
      { GAME_TILE.fieldX, GAME_TILE.fieldZ },
      "the player returns to the machine tile"
    )
    Assert.isFalse(fieldLocked(state), "the corner script releases the field")
  end, debug.traceback)
  if rig ~= nil then
    rig.restore()
  end
  if not ok then
    error(err, 0)
  end
  Assert.equal(rig.imageAcquisitions, 0, "steady draws create no images")
  Assert.equal(rig.cacheReads, 0, "steady draws read no generated files")
end

-- A failing card-game demand (injected, or the generated artifact
-- genuinely absent from the cache view) must never publish a ready
-- bundle: the open surfaces the named failure at the host/runtime
-- boundary, releases its interest back to the exact pre-open pool
-- baseline, returns cleanly to the field, and the same boot reopens
-- cleanly once preparation validates. Fake audio output substitutes
-- the playback boundary in this suite, so cue timing is proven by
-- the component suites, not here.
local function verifyMissingArtifact(scope, versionId, mode)
  -- mode "injected": the derived demand itself reports failure.
  -- mode "absent": the demand validates against a cache view where
  -- the generated artifact is genuinely missing.
  local boot = bootPresented(scope, versionId, mode == "injected", mode == "absent")
  local state = boot.state
  local runtime = boot.runtime
  waitForFieldEntry(state)
  Assert.isTrue(runtime.bagService:add("COIN_CASE", 1), "the scenario seeds the Coin Case through the Bag service")
  confirmPress(state)
  advanceUntil(state, "the corner script answers the failing open", function()
    return foregroundScript(state) == GAME_SCRIPT
  end, 480)
  local baselinePinned = pinnedBytes(state)
  -- Observe only the owning boundaries: the host status while the
  -- child lives, then the faulted return itself -- the host closes
  -- the child inside the faulting tick, the task restores the field,
  -- and the corner script ends faulted with the field unlocked. The
  -- named cause is proven at the screen boundary by the component
  -- suites; here the demand gate's own returned failure is asserted.
  local sawReadyAssets = false
  local returnedToField = false
  for _ = 1, 9600 do
    if hostActive(state) then
      local status = hostOf(state):status()
      if status ~= nil and type(status.assets) == "table" then
        sawReadyAssets = true
      end
    end
    if
      boot.gate.demands >= 1
      and not hostActive(state)
      and foregroundScript(state) ~= GAME_SCRIPT
      and not fieldLocked(state)
    then
      returnedToField = true
      break
    end
    if dialogueModal(state) then
      confirmPress(state)
    else
      step(state)
    end
  end
  Assert.isTrue(returnedToField, "the failing open faults out and returns cleanly to the field: " .. diagnostics(state))
  local expectedFailure = mode == "injected"
      and "voltorb flip generated artifact is unavailable: prepared receipt is missing"
    or "voltorb flip generated artifact is unavailable: prepared receipt does not validate"
  Assert.equal(
    boot.gate.lastFailure,
    expectedFailure,
    "the " .. mode .. " demand returned its named preparation failure"
  )
  Assert.isFalse(sawReadyAssets, "no ready bundle is ever published for the failing open")
  Assert.isTrue(boot.gate.demands >= 1, "the failing open demanded preparation")
  Assert.equal(coinsOf(state), START_COINS, "the failed open moves no coins")
  Assert.equal(scoreOf(state), 0, "the failed open awards no score")
  local failedResources = state.presentationResources.voltorbFlipResources
  Assert.isTrue(failedResources == nil or failedResources._lease == nil, "the failed open releases its lease")

  if mode == "injected" then
    boot.gate.missing = false
  else
    boot.gate.hideArtifact = false
  end
  openCardGame(state, "the machine reopens once the artifact validates")
  waitReady(state, "the recovered card game becomes ready")
  Assert.isTrue(pinnedBytes(state) > baselinePinned, "the recovered open pins its prepared images")
  waitMainMenu(state, "the recovered main menu opens")
  local pinnedAtRecoveredMenu = pinnedBytes(state)
  Assert.isTrue(pinnedAtRecoveredMenu > baselinePinned, "the recovered open holds its interest at the menu")
  closeFromMenu(state, "the recovered application returns")
  Assert.equal(scoreOf(state), 1, "the recovered open awards its score once")
  -- Repeat the recovered cycle at the same stable field state until
  -- per-path lease counts stop moving between closes: legitimate
  -- field pins land once (the first cycles warm them), while a
  -- per-open leak on any path keeps growing its count every cycle
  -- and never stabilizes.
  local recoveredOpens = 1
  local stable = false
  for _ = 1, 3 do
    local before = leaseSnapshot(state)
    openCardGame(state, "the machine reopens for lease stability")
    waitReady(state, "the stability card game becomes ready")
    waitMainMenu(state, "the stability main menu opens")
    closeFromMenu(state, "the stability application returns")
    recoveredOpens = recoveredOpens + 1
    if snapshotsEqual(leaseSnapshot(state), before) then
      stable = true
      break
    end
  end
  Assert.isTrue(stable, "repeated recovered cycles return every path lease count to a stable baseline")
  Assert.equal(scoreOf(state), recoveredOpens, "each recovered open awards its score once")
end

function T.presented_field_opens_plays_and_reopens_the_card_game(scope)
  for _, versionId in ipairs(readyVersions()) do
    verifyJourney(scope, versionId)
  end
end

function T.injected_demand_failure_never_publishes_a_ready_bundle(scope)
  for _, versionId in ipairs(readyVersions()) do
    verifyMissingArtifact(scope, versionId, "injected")
  end
end

function T.absent_generated_artifact_never_publishes_a_ready_bundle(scope)
  for _, versionId in ipairs(readyVersions()) do
    verifyMissingArtifact(scope, versionId, "absent")
  end
end

local suite = GraphicsSmoke.suite(T, {
  capabilities = { "graphics", "rom_dump" },
  tags = { "field", "voltorb-flip", "game-corner" },
})
suite.metadata.derivedAssets = {
  "field-runtime",
  -- The corner interior's map music (SEQ_GS_GAME) rides bank 702, which
  -- the field-runtime roster does not carry.
  "audio-bank:702",
  "map:536",
  "map-data:536",
  "message-bank:603",
  "script-member:910",
  "voltorb-flip:global",
}

return suite
