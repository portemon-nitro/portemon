-- Composes the concrete HeartGold/SoulSilver application over the generic game host.

local Game = require("game.src.Game")
local GameSaveStore = require("libs.hgss.src.save.GameSaveStore")
local SaveFs = require("libs.storage.src.SaveFs")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local NewGame = require("game.hgss.src.newgame.NewGame")
local NewGameInitialization = require("game.hgss.src.newgame.NewGameInitialization")
local FirstPlayCachePreparation = require("game.hgss.src.newgame.FirstPlayCachePreparation")
local SaveLocationPreparation = require("game.hgss.src.field.SaveLocationPreparation")
local NewGamePreparationState = require("game.hgss.src.newgame.NewGamePreparationState")
local PreparedFieldEntry = require("game.hgss.src.field.PreparedFieldEntry")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldPreparationState = require("game.hgss.src.field.FieldPreparationState")
local OakIntroComposition = require("game.hgss.src.newgame.OakIntroComposition")
local DisplayContext = require("libs.ui.src.DisplayContext")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local StartupAssetCache = require("libs.assets.src.StartupAssetCache")

---@class HgssGameOptions
---@field versionId string
---@field cacheFs table<string, unknown> selected epoch's installed generated view
---@field assetRuntime { cacheFs: table<string, unknown>, decoded: table<string, unknown>, preparationQueue: table<string, unknown> } borrowed selected CPU runtime
---@field startupPairIndex integer selected walking pair, forwarded to entry loading stages
---@field entry HgssGameEntry
---@field onExit fun(result: table<string, unknown>|nil)
---@field development boolean?
---@field derivedAssets table<string, function> semantic derived-asset host for gated field entry
---@field devicePreferences table<string, function>? borrowed installation-wide device port, forwarded to field composition
---@field inputProfile table<string, function>? borrowed host input record, forwarded to field composition
---@field hapticFeedback fun(kind: string, source: string?)? optional host haptic effect, forwarded to field composition
---@field fieldMapLoader table<string, unknown>? borrowed metadata-only loader for entry planning
---@field topologyProvider (fun(width: number, height: number): ScreenTopology)? actual host surfaces for every entry route
---@field presentationOverrides table<string, table<string, unknown>>? per-case function overrides by application
---@field martStockResolver (fun(descriptor: table<string, unknown>, context: table<string, unknown>, catalog: table<string, unknown>): table<string, unknown>)? optional game-root mart stock provider
---@field stepSource table<string, unknown>? borrowed installation step source forwarded to the field

---@class HgssGameNewGameEntry
---@field kind "new_game"

---@class HgssGameContinueEntry
---@field kind "continue"
---@field saveId string

---@alias HgssGameEntry HgssGameNewGameEntry|HgssGameContinueEntry

local HgssGame = {}

local function fieldStateOptions(options, saveStore, extra, shared)
  local fieldOptions = {
    development = options.development == true,
    cacheFs = options.cacheFs,
    assetRuntime = options.assetRuntime,
    saveStore = saveStore,
    derivedAssets = options.derivedAssets,
    martStockResolver = options.martStockResolver,
    devicePreferences = options.devicePreferences,
    inputProfile = options.inputProfile,
    hapticFeedback = options.hapticFeedback,
    splRandomState = options.splRandomState,
    stepSource = options.stepSource,
  }
  if extra then
    for key, value in pairs(extra) do
      fieldOptions[key] = value
    end
  end
  if shared then
    for key, value in pairs(shared) do
      fieldOptions[key] = value
    end
  end
  return fieldOptions
end

local function newGameCandidate(saveStore, versionId, cacheFs)
  return NewGame.createCandidate({
    saveService = saveStore,
    versionId = versionId,
    eventState = FieldEventState.new(),
    scriptSymbols = FieldScriptSymbols,
    mapIdentity = NewGameInitialization.initialLocation(cacheFs),
    nowSeconds = os.time(),
  })
end

-- Validates and copies the product-root override record once: only the
-- four case function fields merge per application, unknown case keys and
-- non-functions fail at composition. Unknown application entries ride
-- along copied for their owning slice; each owner consumes only its entry.
---@param overrides table<string, unknown>?
---@return table<string, table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>>?
local function copyPresentationOverrides(overrides)
  if overrides == nil then
    return nil
  end
  assert(type(overrides) == "table", "presentation overrides must be a record")
  local cases = { dualDisplay = true, nativeLike = true, wide = true, tall = true }
  local copied = {}
  for applicationId, entry in pairs(overrides) do
    assert(type(entry) == "table", "the overrides for " .. tostring(applicationId) .. " must be a record")
    local entryCopy = {}
    for key, fn in pairs(entry) do
      assert(cases[key] == true, "unknown presentation override case " .. tostring(key))
      assert(type(fn) == "function", "the override for " .. tostring(key) .. " must be a function")
      entryCopy[key] = fn
    end
    copied[applicationId] = entryCopy
  end
  return copied
end

---@param options HgssGameOptions
---@param game Game
---@param saveStore table<string, unknown>
---@param versionId string
local function installRoutes(options, game, saveStore, versionId)
  -- One actual-display measurement owner and one copied override record
  -- for each retail route, shared by field and Oak presentation. The
  -- committed installation-wide menu policy travels with every fresh
  -- measurement: an explicit choice always wins, while automatic stays on
  -- fit only for a single touch-capable surface on a mobile host and on
  -- the integer lane everywhere else, independent of input or attachments.
  local devicePort = options.devicePreferences
  local hostOS = ""
  if love ~= nil and love.system ~= nil and type(love.system.getOS) == "function" then
    local measured, reported = pcall(love.system.getOS)
    if measured and type(reported) == "string" then
      hostOS = reported
    end
  end
  local function menuScaleModeProvider(topology)
    local committed = "auto"
    if devicePort ~= nil then
      committed = devicePort.current().uiScaling or "auto"
    end
    assert(
      committed == "auto" or committed == "integer" or committed == "fit",
      "the committed menu scaling must be auto, integer, or fit"
    )
    if committed == "integer" then
      return "integer"
    end
    if committed == "fit" then
      return "fit"
    end
    local surfaces = assert(topology.surfaces, "the menu policy decision needs its surfaces")
    if (hostOS == "Android" or hostOS == "iOS") and #surfaces == 1 and surfaces[1].touch == true then
      return "fit"
    end
    return "integer"
  end
  local displayContext = DisplayContext.new({
    topologyProvider = options.topologyProvider,
    menuScaleModeProvider = menuScaleModeProvider,
  })
  local presentationOverrides = copyPresentationOverrides(options.presentationOverrides)
  local derivedAssets = assert(options.derivedAssets, "HgssGame requires the derived-asset host")
  local cacheFs = assert(options.cacheFs, "HgssGame requires the selected epoch's installed generated view")
  local assetRuntime = assert(options.assetRuntime, "HgssGame requires the selected CPU runtime")
  assert(assetRuntime.cacheFs == cacheFs, "HgssGame requires the selected runtime over the installed generated view")
  local oakPrepared -- forward: the Oak lifetime owns the staged bedroom entry
  local function returnToMainMenu()
    game:exit({ kind = "main_menu" })
  end
  local function enterField(record, extraOptions)
    game:setState(FieldState.new(
      record,
      fieldStateOptions(options, saveStore, extraOptions, {
        displayContext = displayContext,
        presentationOverrides = presentationOverrides,
        -- The League ending hands the host its own main-menu route back: the
        -- field never exits the process or resumes the disposed source script.
        returnToMainMenu = returnToMainMenu,
      })
    ))
  end
  local function entryLoader()
    -- The borrowed composition loader plans entry geometry; otherwise a
    -- temporary metadata-only loader over the version cache. Planning
    -- acquires no entries, scenes, or GPU resources through it.
    if options.fieldMapLoader ~= nil then
      return assert(options.fieldMapLoader)
    end
    -- This factory runs once entry planning is ready, so a missing
    -- manifest is a required-artifact integrity failure that raises
    -- directly instead of entering the field.
    local world = assert(
      cacheFs:loadLua(MapAssetCache.worldPath()),
      "field world metadata is unavailable although entry planning is ready"
    )
    local function acquireResidentSource(reference)
      return assetRuntime.preparationQueue:acquireSource(reference)
    end
    return FieldMapLoader.new(cacheFs, world, {
      derivedAssets = derivedAssets,
      assetPreparation = assetRuntime.preparationQueue,
      decoded = assetRuntime.decoded,
      acquireSource = acquireResidentSource,
    })
  end
  local startupPairIndex = options.startupPairIndex
  assert(
    type(startupPairIndex) == "number"
      and startupPairIndex % 1 == 0
      and startupPairIndex >= 1
      and startupPairIndex <= StartupAssetCache.walkerPairCount(),
    "HgssGame requires the selected walking pair 1.." .. tostring(StartupAssetCache.walkerPairCount())
  )
  local function enterPreparation(preparationOptions)
    game:setState(FieldPreparationState.new({
      kind = preparationOptions.kind,
      saveId = preparationOptions.saveId,
      candidate = preparationOptions.candidate,
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      startupPairIndex = startupPairIndex,
      derivedAssets = derivedAssets,
      saveStore = saveStore,
      createLoader = entryLoader,
      enterField = enterField,
      onCancel = returnToMainMenu,
      displayContext = displayContext,
    }))
  end

  local function locationMatches(a, b)
    return type(a) == "table"
      and type(b) == "table"
      and a.mapSymbol == b.mapSymbol
      and a.fieldX == b.fieldX
      and a.fieldZ == b.fieldZ
  end

  local function onOakComplete(result)
    assert(type(result) == "table" and result.playerData ~= nil, "Oak intro completed without a finalized game")
    -- Initialization applies exactly once to the finalized candidate before
    -- the staged bedroom transfers into the field; waiting updates never
    -- apply it again.
    local finalized = NewGameInitialization.apply(result, { cacheFs = cacheFs })
    -- The bedroom was staged for the candidate opening: a diverging
    -- finalized location is a route/data invariant failure, never a silent
    -- rebuild behind a second preparation screen.
    local prepared = assert(oakPrepared, "Oak completed without its prepared field entry")
    oakPrepared = nil
    assert(
      locationMatches(finalized.location, prepared.location),
      "finalized New Game location diverges from the prepared field entry"
    )
    local transfer = prepared:take()
    -- Construction is binary: the field installs directly behind the
    -- covered-entry reveal, and a failure releases the unclaimed transfer
    -- exactly once before propagating.
    local okField, fieldErr = pcall(enterField, finalized, { preparedEntry = transfer, initialFadeIn = true })
    if not okField then
      transfer:dispose()
      error(fieldErr, 0)
    end
  end

  local function bootOakIntro()
    local candidate = newGameCandidate(saveStore, versionId, cacheFs)
    -- The actual opening bedroom stages while the intro plays: the Oak
    -- state polls the entry every update and the final black handoff waits
    -- for its readiness, so the handoff transfers resident resources
    -- directly into the field. The Oak state owns the entry from
    -- composition on; a failed composition releases it here so no
    -- half-built staging escapes.
    local prepared = PreparedFieldEntry.new({
      versionId = versionId,
      cacheFs = cacheFs,
      derivedAssets = derivedAssets,
      location = candidate.location,
      assetRuntime = assetRuntime,
    })
    oakPrepared = prepared
    prepared:poll()
    local ok, stateOrError = pcall(OakIntroComposition.compose, {
      candidate = candidate,
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      onComplete = onOakComplete,
      displayContext = displayContext,
      namingOverrides = presentationOverrides ~= nil and presentationOverrides.naming or nil,
      preparedEntry = prepared,
    })
    if not ok then
      if oakPrepared == prepared then
        oakPrepared = nil
      end
      prepared:dispose()
      error(stateOrError, 0)
    end
    game:setState(stateOrError)
  end

  local function startNewGame()
    -- New Game waits for its semantic intro closure: the candidate and
    -- Oak composition run only inside the ready transfer, so a cold
    -- partial cache shows preparation instead of missing-asset failure.
    game:setState(NewGamePreparationState.new({
      versionId = versionId,
      cacheFs = cacheFs,
      startupPairIndex = startupPairIndex,
      derivedAssets = derivedAssets,
      onReady = bootOakIntro,
      onCancel = returnToMainMenu,
      displayContext = displayContext,
    }))
  end

  if options.entry.kind == "new_game" then
    startNewGame()
  else
    -- Continue enters preparation immediately: the preparation state
    -- loads the saved record at once and overlaps destination demand
    -- with static runtime readiness.
    enterPreparation({ kind = "continue", saveId = options.entry.saveId })
  end
end

-- App-facing first-play preparation for the import path: builds
-- the HGSS semantic-demand coordinator over the borrowed provisioner
-- host. No milestone/location policy lives here; the coordinator owns
-- which closures constitute first play. The optional completion gateway
-- carries the durable attestation answers owned by the import
-- orchestration boundary; the fresh-import path omits it and always
-- compiles the closure.
---@param options { versionId: string, derivedAssets: table<string, function>, completion: table<string, function>?, urgency: "required"|"near"? }
---@return FirstPlayCachePreparation
function HgssGame.newFirstPlayCachePreparation(options)
  return FirstPlayCachePreparation.new(options)
end

---@param options { versionId: string, entryLocation: { mapId: integer, fieldX: integer, fieldZ: integer }, derivedAssets: table<string, function> }
---@return SaveLocationPreparation
function HgssGame.newSaveLocationPreparation(options)
  return SaveLocationPreparation.new(options)
end

---@param options HgssGameOptions
---@return Game
function HgssGame.new(options)
  assert(type(options) == "table", "HgssGame requires options")
  local versionId = assert(options.versionId, "HgssGame requires a versionId")
  assert(type(versionId) == "string" and versionId ~= "", "HgssGame versionId is invalid")
  assert(type(options.onExit) == "function", "HgssGame requires an onExit callback")
  local entry = options.entry
  assert(type(entry) == "table", "HgssGame requires an explicit entry")
  if entry.kind ~= "new_game" then
    assert(entry.kind == "continue", "HgssGame entry kind is invalid")
    assert(type(entry.saveId) == "string" and entry.saveId ~= "", "Continue entry saveId is invalid")
  end

  local game = Game.new({ onExit = options.onExit })

  local saveStore = GameSaveStore.new(SaveFs.global())
  installRoutes(options, game, saveStore, versionId)
  return game
end

return HgssGame
