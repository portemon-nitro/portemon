-- Normal field-runtime coordinator. It joins generated maps through
-- FieldMapLoader, drives the deterministic elevation-aware player, and
-- exposes the field warp transition lifecycle.

local DialoguePresentationLayout = require("libs.hgss.src.ui.DialoguePresentationLayout")
local RadioAudioBindings = require("game.hgss.src.pokegear.RadioAudioBindings")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local PixelScale = require("libs.ui.src.PixelScale")
local FieldActorDefinitionProvider = require("libs.hgss.src.actors.FieldActorDefinitionProvider")
local FieldActorManager = require("libs.hgss.src.actors.FieldActorManager")
local FieldMenuCompositionCoordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
local PartyAssetPrefetch = require("game.hgss.src.field.PartyAssetPrefetch")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldTravelState = require("libs.hgss.src.field.FieldTravelState")
local PlayerData = require("libs.hgss.src.save.PlayerData")
local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
local FieldEntryAssetCache = require("libs.assets.src.field.FieldEntryAssetCache")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local FieldInteractionResolver = require("libs.hgss.src.interaction.FieldInteractionResolver")
local FieldEventResolver = require("libs.hgss.src.interaction.FieldEventResolver")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local FieldMessageProvider = require("libs.hgss.src.interaction.FieldMessageProvider")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FieldPlayerAvatarState = require("libs.hgss.src.actors.FieldPlayerAvatarState")
local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")
local FieldPlayerVisual = require("libs.hgss.src.actors.FieldPlayerVisual")
local FieldZoneIdentity = require("libs.hgss.src.world.FieldZoneIdentity")
local FollowingMonController = require("libs.hgss.src.field.FollowingMonController")
local FollowingMonState = require("libs.hgss.src.save.FollowingMonState")
local GymMechanism = require("libs.hgss.src.field.GymMechanism")
local GymMechanismGeometry = require("libs.hgss.src.field.GymMechanismGeometry")
local GymMechanismState = require("libs.hgss.src.field.GymMechanismState")
local RocketHideoutEffects = require("libs.hgss.src.field.RocketHideoutEffects")
local LighthouseLightUp = require("libs.hgss.src.field.LighthouseLightUp")
local GameSave = require("libs.hgss.src.save.GameSave")
local FieldPoison = require("libs.hgss.src.field.FieldPoison")
local FieldPoisonEffect = require("libs.hgss.src.field.FieldPoisonEffect")
local FieldPoisonSave = require("libs.hgss.src.save.FieldPoisonSave")
local FieldFriendship = require("libs.hgss.src.field.FieldFriendship")
local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")
local FashionCaseState = require("libs.hgss.src.save.FashionCaseState")
local SysInfoState = require("libs.hgss.src.save.SysInfoState")
local HallOfFameState = require("libs.hgss.src.save.HallOfFameState")
local PlayTime = require("libs.hgss.src.save.PlayTime")
local FieldScriptScreenFade = require("libs.hgss.src.transition.FieldScriptScreenFade")
local WarpSystem = require("libs.hgss.src.transition.WarpSystem")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local PokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState")
local Personality = require("libs.mons.src.gen4.Personality")
local MonCache = require("libs.assets.src.MonCache")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local MonCatalog = require("libs.mons.src.MonCatalog")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local MartCache = require("libs.assets.src.MartCache")
local MartService = require("libs.hgss.src.items.MartService")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local VanillaMartStock = require("game.hgss.src.mart.VanillaMartStock")
local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local AlphRules = require("libs.hgss.src.field.AlphRules")
local FieldSession = require("libs.hgss.src.field.FieldSession")
local FieldOverworldLifecycle = require("libs.hgss.src.field.FieldOverworldLifecycle")
local FieldScriptPropAnimations = require("libs.hgss.src.field.FieldScriptPropAnimations")
local AssetNeedsRegistry = require("libs.hgss.src.field.AssetNeedsRegistry")
local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldWindowStyles = require("libs.hgss.src.field.FieldWindowStyles")
local FieldMapNameBanner = require("libs.hgss.src.ui.FieldMapNameBanner")
local FieldShortcutSlide = require("game.hgss.src.field.FieldShortcutSlide")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local MapSceneLoader = require("libs.hgss.src.presentation.MapSceneLoader")
local TimeOfDayProps = require("libs.hgss.src.presentation.TimeOfDayProps")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local NeighborRing = require("libs.hgss.src.presentation.NeighborRing")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local FieldWeatherCache = require("libs.assets.src.field.FieldWeatherCache")
local FollowerInteractionCache = require("libs.assets.src.field.FollowerInteractionCache")
local FieldWeatherResolver = require("libs.hgss.src.world.FieldWeatherResolver")
local DisplayContext = require("libs.ui.src.DisplayContext")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local FieldEntranceIndicatorRuntime = require("game.hgss.src.field.FieldEntranceIndicatorRuntime")
local FieldActorEmoteRuntime = require("game.hgss.src.field.FieldActorEmoteRuntime")
local FieldPresentation = require("data.manifests.field_presentation")
local FieldPixelScale = require("libs.hgss.src.presentation.FieldPixelScale")
local FieldWorldSwapCoordinator = require("game.hgss.src.field.FieldWorldSwapCoordinator")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")
local FieldBattleCoordinator = require("game.hgss.src.field.FieldBattleCoordinator")
local CAMERA_PROFILES_PATH = FieldCameraCache.profilesPath()
local LocalClock = require("game.src.LocalClock")
local RepoFs = require("libs.storage.src.RepoFs")
local WindowConfig = require("game.src.WindowConfig")

local function composeStarterBalls(runtime)
  local StarterLabBallController = require("game.hgss.src.field.StarterLabBallController")
  local function currentScene()
    local current = runtime.session and runtime.session.currentMap or runtime.runtimeMap
    return assert(current and (current.sceneRuntime or current))
  end
  return StarterLabBallController.new({
    eventState = runtime.eventState,
    party = runtime.monService,
    flags = {
      gotTm51 = FieldScriptSymbols.flagsByName.FLAG_GOT_TM51_FROM_FALKNER,
      metPasserbyBoy = FieldScriptSymbols.flagsByName.FLAG_MET_PASSERBY_BOY,
    },
    sceneOf = currentScene,
  })
end

-- Predicted working-set driver (private to this runtime): one soft-demand
-- epoch over the already computed current/near map membership from the
-- residency coordinator and the map loader. It joins published field music,
-- soundplate, and script-audio sequences to audio bank demand through the
-- audio controller; scene and menu images already flow through the existing
-- prefetch, so the driver only leans on it and prunes at epoch commit.
-- Prediction is soft interest: live voices, staged scenes, and borrowed
-- chrome keep hard ownership and may exceed the idle budgets, with the
-- admitted-but-uncovered gap reported by the provider census. The epoch
-- recomputes only when its fingerprint changes (map, coverage, audio
-- override, modal hold, or day/night band) and the script index memo holds
-- a single entry; steady-state updates only adopt ready payloads.
local PredictionDriver = {}
PredictionDriver.__index = PredictionDriver

-- CPU seconds one host update may spend preparing enrolled assets; a single
-- unit of work may overshoot it.
local ASSET_NEEDS_STEP_SECONDS = 0.006

---@class PredictionDriver
---@field epoch integer
---@field tier1 string?
---@field _tier1Inputs table<string, unknown> scalars behind the memoized change signal
---@field _tier1Signal string? memoized change signal of the recorded scalars
---@field fingerprint string?
---@field scriptIndex table<string, unknown>?|false single-entry published script index memo (false until first load)
---@field new fun(): PredictionDriver
---@field _tier1 fun(self: PredictionDriver, runtime: FieldRuntime): string?
---@field _scriptSymbols fun(self: PredictionDriver, runtime: FieldRuntime, fieldData: table<string, unknown>?): string[]?
---@field _commit fun(self: PredictionDriver, runtime: FieldRuntime, currentId: integer, orderedIds: integer[])
---@field refresh fun(self: PredictionDriver, runtime: FieldRuntime)

---@return PredictionDriver
function PredictionDriver.new()
  return setmetatable(
    { epoch = 0, tier1 = nil, fingerprint = nil, scriptIndex = false, _tier1Inputs = {}, _tier1Signal = nil },
    PredictionDriver
  )
end

-- Scalar change signal with no table allocation: current map, effective
-- music, controller round, modal hold, day/night band, and coverage anchor.
---@param runtime FieldRuntime
---@return string?
function PredictionDriver:_tier1(runtime)
  local audio = runtime.audio
  if audio == nil or type(audio.effectiveMusic) ~= "function" then
    return nil
  end
  local currentId = runtime.runtimeMap ~= nil and runtime.runtimeMap.mapId or nil
  if runtime.session ~= nil and runtime.session.currentMap ~= nil then
    currentId = runtime.session.currentMap.mapId
  end
  local effectiveOk, effective = pcall(audio.effectiveMusic, audio)
  local audioEpoch = 0
  if type(audio.predictionEpoch) == "function" then
    local epochOk, epoch = pcall(audio.predictionEpoch, audio)
    if epochOk and type(epoch) == "number" then
      audioEpoch = epoch
    end
  end
  local held = 0
  if runtime.session ~= nil and type(runtime.session.isForegroundHoldActive) == "function" then
    local active = runtime.session:isForegroundHoldActive()
    assert(type(active) == "boolean", "field foreground hold reports a boolean")
    held = active and 1 or 0
  end
  local band = ""
  if type(runtime.mapMusicDayNight) == "function" then
    local bandOk, value = pcall(runtime.mapMusicDayNight)
    if bandOk and type(value) == "string" then
      band = value
    end
  end
  local anchorX, anchorZ = nil, nil
  local residency = runtime.residency
  local coverage = residency ~= nil and residency.coverage or nil
  local anchored = coverage ~= nil
  if coverage ~= nil then
    anchorX, anchorZ = coverage.anchorX, coverage.anchorZ
  end
  if currentId == nil or not effectiveOk then
    return nil
  end
  -- The signal string rebuilds only when one of its scalars changed.
  local last = self._tier1Inputs
  if
    self._tier1Signal ~= nil
    and last.currentId == currentId
    and last.effective == effective
    and last.audioEpoch == audioEpoch
    and last.held == held
    and last.band == band
    and last.anchored == anchored
    and last.anchorX == anchorX
    and last.anchorZ == anchorZ
  then
    return self._tier1Signal
  end
  last.currentId, last.effective, last.audioEpoch, last.held = currentId, effective, audioEpoch, held
  last.band, last.anchored, last.anchorX, last.anchorZ = band, anchored, anchorX, anchorZ
  local anchor = anchored and (tostring(anchorX) .. "," .. tostring(anchorZ)) or ""
  self._tier1Signal = table.concat({
    "m" .. tostring(currentId),
    "u" .. tostring(effective),
    "e" .. tostring(audioEpoch),
    "h" .. tostring(held),
    "b" .. band,
    "a" .. anchor,
  }, "|")
  return self._tier1Signal
end

-- Best-effort transitive script-audio symbols for one field record's script
-- member, through the published script index. The index memo holds a single
-- entry for the runtime lifetime; an unavailable index simply contributes
-- no script banks.
---@param runtime FieldRuntime
---@return table<string, unknown>? index the published script index, nil when unavailable
function PredictionDriver:_scriptIndex(runtime)
  local cacheFs = runtime.cacheFs
  if cacheFs == nil or type(cacheFs.loadLua) ~= "function" then
    return nil
  end
  if self.scriptIndex == false then
    -- The per-member closures live in the active generation's index; the
    -- active selector next to it only names that generation.
    local ok, active = pcall(function()
      local ScriptCache = require("libs.assets.src.ScriptCache")
      return ScriptCache.loadActive(cacheFs)
    end)
    if not ok or type(active) ~= "table" then
      self.scriptIndex = nil
    else
      self.scriptIndex = active.index
    end
  end
  return self.scriptIndex or nil
end

---@param runtime FieldRuntime
---@param fieldData table<string, unknown>?
---@return string[]?
function PredictionDriver:_scriptSymbols(runtime, fieldData)
  local memberId = type(fieldData) == "table" and fieldData.scriptBankId or nil
  if type(memberId) ~= "number" then
    return nil
  end
  if self:_scriptIndex(runtime) == nil then
    return nil
  end
  local ok, closure = pcall(function()
    local ScriptCache = require("libs.assets.src.ScriptCache")
    return ScriptCache.audioSequencesForMember(self.scriptIndex, memberId)
  end)
  if not ok then
    return nil
  end
  return closure --[[@as string[]?]]
end

-- Commits one epoch: current-first/near-second bank admission with all
-- independent banks enrolled before polling, then a predicted-shielded
-- trim and stale-interest cancellation, and one image-pool prune. Near-map
-- failures are isolated per map so they never corrupt the current state.
---@param runtime FieldRuntime
---@param currentId integer
---@param orderedIds integer[] current-first map order
function PredictionDriver:_commit(runtime, currentId, orderedIds)
  local audio = assert(runtime.audio, "prediction commit requires its audio service")
  local residency = runtime.residency
  local currentFieldData
  if residency ~= nil and type(residency.mapForId) == "function" then
    local ok, currentMap = pcall(function()
      return residency:mapForId(currentId)
    end)
    if ok and type(currentMap) == "table" then
      currentFieldData = currentMap.fieldData
    end
  end
  if currentFieldData == nil and runtime.runtimeMap ~= nil then
    currentFieldData = runtime.runtimeMap.fieldData
  end
  local currentBanks = {} ---@type integer[]
  if currentFieldData ~= nil then
    local ok, banks = pcall(function()
      return audio:predictedBanksFor(currentFieldData, self:_scriptSymbols(runtime, currentFieldData))
    end)
    if ok and type(banks) == "table" then
      currentBanks = banks
    end
  end
  local nearBanks = {} ---@type integer[]
  local seenBank = {} ---@type table<integer, boolean>
  for _, bankId in ipairs(currentBanks) do
    seenBank[bankId] = true
  end
  for _, mapId in ipairs(orderedIds) do
    if mapId ~= currentId and residency ~= nil and type(residency.mapForId) == "function" then
      local ok, runtimeMap = pcall(function()
        return residency:mapForId(mapId)
      end)
      local fieldData = ok and type(runtimeMap) == "table" and runtimeMap.fieldData or nil
      if fieldData ~= nil then
        local banksOk, banks = pcall(function()
          return audio:predictedBanksFor(fieldData, nil)
        end)
        if banksOk and type(banks) == "table" then
          for _, bankId in ipairs(banks) do
            if not seenBank[bankId] then
              seenBank[bankId] = true
              nearBanks[#nearBanks + 1] = bankId
            end
          end
        end
      end
    end
  end
  -- Enroll every independent bank before polling: background enrollment
  -- never blocks the update, and the single drain below adopts whatever
  -- completed meanwhile.
  pcall(function()
    audio:prewarmAudioBanksBackground(currentBanks)
  end)
  for _, bankId in ipairs(nearBanks) do
    pcall(function()
      audio:prewarmAudioBanksBackground({ bankId })
    end)
  end
  pcall(function()
    audio:drainBackgroundSamples()
  end)
  -- Current-first keep order for the admission-aware trim, then stale
  -- background interest outside the predicted set is dropped.
  local keep = {} ---@type string[]
  local seenKey = {} ---@type table<string, boolean>
  local function noteKeys(bankId)
    local keysOk, keys = pcall(function()
      return audio:bankSampleKeys(bankId)
    end)
    if keysOk and type(keys) == "table" then
      for _, key in ipairs(keys) do
        if not seenKey[key] then
          seenKey[key] = true
          keep[#keep + 1] = key
        end
      end
    end
  end
  for _, bankId in ipairs(currentBanks) do
    noteKeys(bankId)
  end
  for _, bankId in ipairs(nearBanks) do
    noteKeys(bankId)
  end
  local keepSet = {} ---@type table<string, boolean>
  for _, key in ipairs(keep) do
    keepSet[key] = true
  end
  pcall(function()
    audio:cancelUnpredictedSamples(keepSet)
  end)
  -- Image idle trim lands here at epoch commit, never on draw.
  if runtime.imageAssets ~= nil and type(runtime.imageAssets.prune) == "function" then
    pcall(function()
      runtime.imageAssets:prune()
    end)
  end
  self:_commitAssetNeeds(runtime, currentFieldData)
end

-- The needs of one script member: the published index closure plus the needs
-- of any override-layer resource of that member. A malformed index
-- contributes nothing; the synchronous path raises if it ever needs the asset.
---@param index table<string, unknown> the published script index
---@param memberId integer
---@param overrideNeeds fun(id: string): string[]? needs of an id's override resource, nil when it has none
---@return table<string, true> needs set of `kind:id` keys
local function needsForMember(index, memberId, overrideNeeds)
  local ScriptCache = require("libs.assets.src.ScriptCache")
  local needs = {}
  for _, key in ipairs(ScriptCache.assetNeedsForMember(index, memberId) or {}) do
    needs[key] = true
  end
  if type(index.resources) == "table" then
    for _, entry in ipairs(index.resources) do
      if entry.member == memberId then
        for _, key in ipairs(overrideNeeds(entry.id) or {}) do
          needs[key] = true
        end
      end
    end
  end
  return needs
end

-- Enrolls the assets the current map's scripts need (the published index
-- closure plus any override-layer resource of that script member) with the
-- registry, which prepares them in the background, and drops every other
-- need. Maps without a script member need nothing.
---@param runtime FieldRuntime
---@param fieldData table<string, unknown>?
function PredictionDriver:_commitAssetNeeds(runtime, fieldData)
  local memberId = type(fieldData) == "table" and fieldData.scriptBankId or nil
  local needs = {} ---@type table<string, true>
  if type(memberId) == "number" then
    local index = self:_scriptIndex(runtime)
    if index ~= nil then
      local scriptRegistry = runtime.scripts ~= nil and runtime.scripts.registry or nil
      needs = needsForMember(index, memberId, function(id)
        return scriptRegistry ~= nil and scriptRegistry:overrideAssetNeeds(id) or nil
      end)
    end
  end
  for key in pairs(needs) do
    runtime.assetNeeds:enroll(key)
  end
  runtime.assetNeeds:retain(needs)
end

-- Advances the soft epoch when its fingerprint changed; steady-state
-- updates only adopt ready background payloads. Headless runtimes without
-- a shared preparation worker stay on the synchronous path and skip.
---@param runtime FieldRuntime
function PredictionDriver:refresh(runtime)
  if runtime.assetPreparation == nil then
    return
  end
  local audio = runtime.audio
  local residency = runtime.residency
  if audio == nil or residency == nil then
    return
  end
  if type(audio.predictedBanksFor) ~= "function" then
    return
  end
  local tier1 = self:_tier1(runtime)
  if tier1 == nil then
    return
  end
  if tier1 == self.tier1 then
    if type(audio.drainBackgroundSamples) == "function" then
      audio:drainBackgroundSamples()
    end
    return
  end
  local committed, near, loaderIds = {}, {}, {}
  if type(residency.predictionMembership) == "function" then
    local ok, committedIds, nearIds = pcall(function()
      return residency:predictionMembership()
    end)
    if not ok then
      return
    end
    committed, near = committedIds or {}, nearIds or {}
  end
  local loader = runtime.mapLoader
  if loader ~= nil and type(loader.nearDemandIds) == "function" then
    local ok, ids = pcall(function()
      return loader:nearDemandIds()
    end)
    if ok and type(ids) == "table" then
      loaderIds = ids
    end
  end
  local currentId = runtime.runtimeMap ~= nil and runtime.runtimeMap.mapId or nil
  if runtime.session ~= nil and runtime.session.currentMap ~= nil then
    currentId = runtime.session.currentMap.mapId
  end
  if currentId == nil then
    return
  end
  local ordered, seen = {}, {} ---@type integer[], table<integer, boolean>
  local function note(id)
    if type(id) == "number" and not seen[id] then
      seen[id] = true
      ordered[#ordered + 1] = id
    end
  end
  note(currentId)
  for _, group in ipairs({ near, committed, loaderIds }) do
    for _, id in ipairs(group) do
      if id ~= currentId then
        note(id)
      end
    end
  end
  local union = {} ---@type string[]
  for _, id in ipairs(ordered) do
    union[#union + 1] = tostring(id)
  end
  local fingerprint = tier1 .. "#" .. table.concat(union, ",")
  if fingerprint == self.fingerprint then
    self.tier1 = tier1
    if type(audio.drainBackgroundSamples) == "function" then
      audio:drainBackgroundSamples()
    end
    return
  end
  self.tier1 = tier1
  self.fingerprint = fingerprint
  self.epoch = self.epoch + 1
  self:_commit(runtime, currentId --[[@as integer]], ordered)
end

-- The script party composition: the modal selection surface over the
-- live party. The blocking selection task receives it through scheduler
-- services; no script code requires the concrete host module after this
-- composition step. A missing manifest fails the boot loudly with no
-- half-built host.
---@param runtime FieldRuntime
---@param cacheFs table<string, unknown> CacheFs-shaped
---@return table<string, unknown> the script-owned party selection host
local function buildPartySelectionHost(runtime, cacheFs)
  local PartySelectionHost = require("game.hgss.src.field.PartySelectionHost")
  local PartyCache = require("libs.assets.src.PartyCache")
  local partyOverrides = runtime.presentationOverrides ~= nil and runtime.presentationOverrides.party or nil
  local function measureDisplay()
    return runtime.presentationDisplay
  end
  -- The icon preparation binding belongs to the presentation lifetime
  -- and may postdate this host: resolve it per open, when a screen is
  -- actually constructed, mirroring the application factories.
  local function prepareIcons(iconKeys)
    local binding =
      assert(runtime._partyIconPreparation, "script party selection requires its icon preparation binding")
    return binding.prepare(iconKeys)
  end
  local function cancelIconPreparation()
    local binding =
      assert(runtime._partyIconPreparation, "script party selection requires its icon preparation binding")
    binding.cancel()
  end
  return PartySelectionHost.new({
    service = assert(runtime.monService, "the script party host requires the live mon service"),
    manifest = PartyCache.loadManifest(cacheFs),
    uiManifest = runtime.uiManifest,
    measureDisplay = measureDisplay,
    overrides = partyOverrides,
    prepareIcons = prepareIcons,
    cancelIconPreparation = cancelIconPreparation,
  })
end

---@class FieldRuntimeOptions
---@field fieldScaleConfig table<string, unknown>?
---@field viewportWidth integer?
---@field viewportHeight integer?
---@field screenTopology ScreenTopology?
---@field displayContext DisplayContext? shared actual-display measurement owner (defaults to a runtime-owned context)
---@field displayGraphics table<string, unknown>? graphics namespace for the default display context
---@field presentationOverrides table<string, table<string, unknown>>? product-root per-case function overrides by application
---@field martStockResolver (fun(descriptor: table<string, unknown>, context: table<string, unknown>, catalog: table<string, unknown>): table<string, unknown>)? game-root mart stock policy
---@field overrideFs table<string, unknown>? read-shaped repository filesystem override
---@field presentation boolean?
---@field preparedEntry table<string, unknown>? one-shot staged entry transfer; the runtime claims its loader, queue, and the prepared coverage
---@field scriptHosts table<string, unknown>? deterministic host boundaries for script effects
---@field dayNight (fun(): string)? deterministic day/night source for the field-music policy
---@field audioOutput table<string, unknown>? { audio: table<string, unknown>, sound: table<string, unknown> } audio-output host namespaces for the LÖVE sink (defaults to love.audio + love.sound)
---@field devicePreferences table<string, function>? borrowed installation-wide device port (never serialized)
---@field inputProfile table<string, function>? borrowed host input record (never serialized)
---@field derivedAssets table<string, function>? semantic derived-asset host
---@field cacheFs table<string, unknown> selected epoch's installed generated view
---@field assetRuntime { cacheFs: table<string, unknown>, decoded: table<string, unknown>, preparationQueue: table<string, unknown> } borrowed selected CPU runtime
---@field localClock LocalClock? injectable host-local civil-time boundary
---@field weatherClock table<string, unknown>? injectable host boundary { today()->{month,day}, hasPenalty()->boolean }
---@field saveStore FieldRuntimeSaveStore? global publication owner

---@class FieldRuntimeScriptHosts
---@field fieldAudio table<string, unknown>? field map audio policy test adapter
---@field audio table<string, unknown>?
---@field camera table<string, unknown>?
---@field screen table<string, unknown>?
---@field events table<string, unknown>?

---@class FieldRuntimeSaveStore
---@field save fun(self: FieldRuntimeSaveStore, record: table<string, unknown>)
---@field publishFirst fun(self: FieldRuntimeSaveStore, record: table<string, unknown>)

---@class FieldRuntimeSaveFeedback
---@field pose string? held saving pose while the saved message shows
---@field durable string? durable restored after the message closes
---@field sePlayed boolean whether the save jingle has played
---@field hold integer fixed ticks held after the jingle starts, covering its full audible length

---@class FieldRuntime
---@field versionId string
---@field fieldMoveEffectStep (fun(cue: table<string, unknown>))? source-tick presenter for live field-move effects
---@field overrideFs table<string, unknown> read-shaped repository filesystem
---@field saveId string
---@field game table<string, unknown> finalized unpublished game or normalized loaded GameSave
---@field viewportWidth integer
---@field viewportHeight integer
---@field screenTopology ScreenTopology?
---@field fieldPixelScale FieldPixelScale
---@field saveStatus string?
---@field returnToMainMenu (fun())? the host's own main-menu route the League ending hands back
---@field stepSource table<string, unknown>? borrowed installation step source for the bound companion child
---@field private _walkerLaunchRefusal string? diagnostic of the last refused warm shortcut launch
---@field private _walkerLiveDirty boolean? a live companion transfer awaits its retail-equivalent save
---@field private _walkerRefusalNoticeTick integer? field tick when the last warm refusal was published as a notice
---@field private _pendingTitleReturn boolean? explicit Options quit awaiting modal closure
---@field private _walkerAvailable fun(): boolean? live companion eligibility query owned beside the PC host
---@field endingPresentation table<string, unknown>? the ending's prepared presentation bundle owner
---@field gameClear table<string, unknown>? the League ending coordinator (nil before composition / after teardown)
---@field private _endingUi boolean? whether the League ending owns the field's modal input lane
---@field saveStore FieldRuntimeSaveStore? global publication owner
---@field savePublished boolean whether the reserved record has been published
---@field saveFeedback FieldRuntimeSaveFeedback? manual-save jingle/hold/pose-restore stepper state (nil outside the saved-message hold)
---@field saveCoordinator FieldSaveCoordinator required save capture/publication owner
---@field worldSwapCoordinator FieldWorldSwapCoordinator required staged transition/world owner
---@field menuComposer FieldMenuCompositionCoordinator required menu/presentation composition owner
---@field playerData table<string, unknown> the validated profile/options authority (PlayerData shape)
---@field avatar table<string, unknown> the gender-selected compiled avatar capability
---@field playerAvatar FieldPlayerAvatarState? the one avatar transition owner
---@field monCatalog MonCatalog the immutable domain mon catalog behind the live party
---@field itemCatalog ItemCatalog the shared item catalog behind mon and later Bag composition
---@field monLanguage string the semantic language key the mon catalog was built for
---@field monService HgssMonService the live party/creation/script mon service
---@field pokewalkerState PokewalkerState? the owned walker bucket restored beside the saved domains (nil after teardown)
---@field _partyPrefetchRevision integer? last warmed party revision, nil before the first warmup
---@field _partyPrefetchCooldown number? seconds until a deferred party warmup retries, failing closed at zero
---@field _partyPrefetchManifests PartyAssetPrefetch.Manifests selector manifests retained across party warmups
---@field _placementMemo { count: integer, next: integer, [integer]: table<string, unknown> }? bounded fieldUiPlacement memo
---@field _timeOfDaySample table<string, unknown>? reused civil-time record behind the field time-of-day refresh
---@field fashionCase FashionCaseState live accessory inventory restored from the save
---@field sysInfo SysInfoState live system-info state (mystery-gift flag and first clear) restored from the save
---@field hallOfFame HallOfFameState live Hall of Fame history restored from the save
---@field daycare DaycareService? the one Day Care custody/step/service owner (nil before composition / after teardown)
---@field npcTrade NpcTradeService? the one NPC exchange and loan owner (nil before composition / after teardown)
---@field moveTutor MoveTutorService? the ordered relearn query and teaching owner (nil before composition / after teardown)
---@field battlePoints BattlePointsState? the saved Battle Point wallet (nil before composition / after teardown)
---@field battleFrontierRecords BattleFrontierRecords? the source-owned five-record Trainer Card counters (nil before composition / after teardown)
---@field pointsBox FieldPointsBox? the transient source points window the field draw renders
---@field followerInteractionCatalog table<string, unknown> generated follower interaction rules
---@field followerReactionTicks table<string, integer> follower reaction emote kind -> emote action duration
---@field bagService HgssBagService the live bag/inventory service
---@field martService MartService the live mart inventory/session service
---@field dailyEvents table<string, unknown>? the one ordered daily dispatcher and lottery owner (nil after teardown)
---@field martHost table<string, unknown> the one script-owned mart child host
---@field savingsBox table<string, unknown>? the transient source savings window the field draw renders
---@field bankHost table<string, unknown>? the one script-owned Mom bank transfer host
---@field kurtBoxHost table<string, unknown> the one script-owned Kurt selector host
---@field moneyBox FieldMoneyBox? the transient source money window the field draw renders
---@field apricornTreePresentation table<string, function>? presentation assets invalidation owner
---@field actorPresentation table<string, function>? borrowed field actor residency owner, published by FieldState while it presents
---@field martStockResolver function the selected mart stock provider
---@field battleCoordinator FieldBattleCoordinator concrete owner of the battle lifetime
---@field pendingEncounterId integer|nil prepared unconsumed encounter identity
---@field pendingEncounter table<string, unknown>? prepared unconsumed encounter
---@field _trainerCatalog table<string, unknown>? composed immutable trainer template catalog (nil before composition)
---@field _trainerFactory table<string, unknown>? composed native trainer party materializer (nil before composition)
---@field trainerEncounter TrainerEncounterCoordinator? the source trainer engagement owner (nil before composition)
---@field _encounterCatalog table<string, unknown>? composed immutable encounter table catalog (nil before composition)
---@field _outbreakOptions table<integer, table<string, unknown>>?|nil immutable eligible daily outbreak choices (nil before composition/after teardown)
---@field _battleHost table<string, unknown>? narrow battle host for script battle tasks
---@field roamerState table<string, unknown>? the owned roamer and encounter persistence
---@field pendingWarpForm string? the source form of the warp currently starting (nil for an ordinary warp)
---@field pokedexCatalog table<string, unknown>? the borrowed generated dex catalog behind knowledge (nil after teardown)
---@field dexKnowledge table<string, unknown>? the owned dex knowledge
---@field gameStats table<string, unknown>? the owned game-stats owner
---@field berryPots table<string, unknown>? the owned four-pot domain (nil before composition)
---@field pokegearState table<string, unknown> the owned companion state, calendar checkpoint, and persisted draw seeds
---@field pokegearRandom table<string, unknown>? the live companion draw pair (nil after teardown)
---@field pokegearCalendar table<string, unknown>? the companion-local civil calendar adapter (nil after teardown)
---@field pokegearManifest table<string, unknown>? the compiled companion family (nil after teardown)
---@field pokegearCatalog table<string, unknown>? the borrowed compiled contact catalog (nil after teardown)
---@field private _radioAudioBindingRecord table<string, unknown>|nil the supplied binding the projection was built from
---@field private _radioAudioBinding RadioAudioBindings|nil the validated semantic radio role projection
---@field pokegear table<string, unknown>? the composed companion feature bundle (nil after teardown)
---@field pokegearApplications table<string, unknown>? the companion script host the feature composes (nil after teardown)
---@field incomingCalls table<string, unknown>? the owned ambient incoming-call coordinator (nil after teardown)
---@field playerDataContext table<string, unknown>? the generated charmap and frame-index context behind player validation
---@field bagCursor BagCursor the runtime-only field bag cursor
---@field partyMenu table<string, unknown>? the owned menu composition (nil before composition / after teardown)
---@field menuLaneWarps table<string, unknown>? the long-lived menu-origin warp service (nil before composition / after teardown)
---@field followingMon FollowingMonController|nil the one derived follower controller (nil after teardown)
---@field celebiTimeTravelScene table<string, unknown>|nil runtime-owned headless Celebi cutscene state
---@field hoOhAppearanceScene table<string, unknown>? runtime-owned Bell Tower cutscene state
---@field followingMonTransition FollowingMonTransitionController|nil the one transient follower-transition owner (nil after teardown)
---@field fieldReflections FieldReflections? the map-object reflection owner (nil after teardown)
---@field followerTransitionDefinition table<string, unknown>? the compiled follower-transition definition behind the transient owner
---@field starterBalls table<string, unknown>? the Elm starter-ball runtime-prop controller (nil after teardown)
---@field session FieldSession
---@field overworld FieldOverworldLifecycle
---@field propAnimations FieldScriptPropAnimations
---@field actors FieldActorManager
---@field actorAssets FieldActorAssets
---@field dialogue FieldDialogueController?
---@field signpost FieldSignpostController the fixed-tick signpost controller (script-owned via ScriptSignpostHost)
---@field auxiliaryFieldUi AuxiliaryFieldUi?
---@field contextChoiceProvider ContextChoiceProvider?
---@field starterProvider table<string, unknown> the hand-editable default starter roster, injected into the starter task
---@field starterChoice StarterChoiceState? the modal starter-choice surface the blocking task opens and closes
---@field partySelection table<string, unknown>? the modal script-party surface the blocking selection task opens and closes
---@field monNaming MonNamingState the script-owned Pokemon Naming Screen host
---@field menuHost FieldMenuHost?
---@field yesNoHost FieldYesNoHost? the live choice presentation host shared by the session, the script dialogue host, and field draw
---@field actionKeys table<string, boolean>?
---@field cancelKeys table<string, boolean>?
---@field menuKeys table<string, boolean>?
---@field presentation boolean
---@field windowStyles FieldWindowStyles the immutable per-runtime window style catalogue
---@field fontDef table<string, unknown> the generated field font and charmap
---@field fieldEntryManifest FieldEntryAssetCache.Manifest the compiled map-name banner skins, palettes, and eligibility
---@field mapNameBanner FieldMapNameBanner? the transient area-name banner controller (nil after teardown)
---@field shortcutSlide FieldShortcutSlide? the closed-menu shortcut cluster's slide (nil after teardown)
---@field scriptHosts FieldRuntimeScriptHosts?
---@field transitionPanel "exit"|"enter"|nil
---@field applications FieldApplicationRegistry the immutable per-runtime destination application catalogue
---@field applicationHost FieldApplicationHost the one application modal owner the session steps
---@field pcApplicationHost PcApplicationHost the one script-owned PC child host
---@field pcTerminal table<string, unknown> source PC query and prop-effect owner
---@field pokeathlonSave PokeathlonSave? the persisted pokeathlon achievements owner behind the statistic and fan-count commands
---@field pokeathlonTeams table<string, unknown>? the compiled solo opposing teams the encounter catalog publishes, consumed by course admission
---@field safariZone SafariZone? the solo Safari zone owner behind layouts, visits and encounters
---@field _safariBallsOutQueued boolean? true while the zero-ball field fallback already queued its closing script
---@field bugContest BugContest? the one transient bug-contest session owner slot, bound at admission
---@field bugContestScriptHost BugContestScriptHost? the script-side contest service adapter over this runtime
---@field _contestTimeoutClaimed boolean? true once the time-up script dispatch is claimed for the live session
---@field displayContext DisplayContext the actual-display measurement owner (shared or runtime-owned)
---@field presentationDisplay DisplayMeasurement? the complete measured display rendering and menu input share
---@field _displayTopology ScreenTopology? the latest resize topology tracked by the default display context
---@field presentationOverrides table<string, table<string, unknown>>? product-root per-case function overrides by application
---@field dayNight fun(): string?
---@field audioOutput table<string, unknown>?
---@field devicePreferences table<string, function>? borrowed installation-wide device port for the Options factory
---@field inputProfile table<string, function>? borrowed host input record for the field presentation
---@field optionsPresentationFactory (fun(): FieldPresentationResources.OptionsPresentationPort)? field-lifetime per-open options presentation factory, installed by the presented state and absent in headless runtimes
---@field derivedAssets table<string, function>?
---@field audio FieldAudioController? production-composed audio service (absent when only a recording script adapter is injected, without an audio-output host)
---@field mapMusicDayNight (fun(): string)? production-composed day/night band source for the map-music lookup (present whenever the production composition exists)
---@field assetNeeds AssetNeedsRegistry the script-declared asset preparation registry
---@field audioSink LoveAudioSink? production-composed LÖVE output sink (absent without an audio-output host)
---@field audioComposition table<string, unknown>? field-owned audio composition (sink plus voices plus provider)
---@field acquireSource fun(reference: ResidentCache.BlobRef): table<string, unknown>? resident source acquirer of the borrowed selected runtime
---@field screenFade FieldScriptScreenFade the production semantic script screen-fade controller (fade_screen/wait_fade); always composed, advanced once after each field tick
---@field scentTint FieldScentTint the Honey/Sweet Scent screen tint; always composed, advanced once after each field tick
---@field fishingHost FieldFishingHost the fishing rod host seam and its pose and "!" mark; always composed
---@field localClock LocalClock the shared host-local civil-time boundary
---@field weatherClock table<string, unknown> injectable host boundary { today()->{month,day}, hasPenalty()->boolean }
---@field fieldEntranceIndicator FieldEntranceIndicator
---@field fieldEntranceIndicatorAsset table<string, unknown>
---@field fieldEffectAssets table<string, unknown>
---@field pokemonCareHost PokemonCareScriptHost? the one script-owned care child host
---@field _pokemonCarePresentation { id: integer, acquire: fun(request: table<string, unknown>): table<string, unknown> }? presented care asset binding
---@field _pokemonCareBindingId integer? care binding identity counter
---@field pokemonCenterHeal PokemonCenterHealFlow? source-owned Pokémon Center choreography
---@field blackoutFlow FieldBlackoutFlow? runtime-owned whiteout presentation and recovery flow
---@field fieldPoison FieldPoison? the overworld poison step counter behind field damage ticks
---@field fieldFriendship FieldFriendship? the overworld walking-friendship counter behind the 128-step party tick
---@field poisonEffect FieldPoisonEffect? the retail HBlank wobble behind damage ticks; always composed, advanced once per source frame
---@field poisonCure { slots: integer[], index: integer }? pending cure-message chain behind a survive tick
---@field pokemonCenterHealDefinition table<string, unknown>? generated healing-ball asset definition
---@field physicalCoverage FieldCoverage?
---@field preparedCoverage FieldCoverage? staged outdoor Continue coverage, adopted once by initial map composition
---@field residency FieldResidencyCoordinator?
---@field assetPreparation AssetPreparationQueue borrowed selected preparation queue
---@field decoded table<string, unknown> borrowed selected decoded CPU owner
---@field _predictionDriver table<string, unknown>? soft current/near working-set epoch owner
---@field imageAssets ImageAssetPool? presentation-only session image owner borrowed by every field scene (nil when headless)
local FieldRuntime = {}
FieldRuntime.__index = FieldRuntime

-- The world catalog's matrix member of one outdoor logical map: structural
-- membership, available before (and without) visual realization. Shared by boot
-- composition and the covered transition's destination staging.
---@param runtime FieldRuntime
---@param logicalMap table<string, unknown>
---@return integer
local function mapMatrixMemberId(runtime, logicalMap)
  local world = runtime.mapLoader.world
  local mapIndex = assert(world.byId[logicalMap.mapId], "outdoor map catalog record is required")
  local mapRecord = assert(world.maps[mapIndex], "outdoor map catalog record is missing")
  return assert(mapRecord.matrix.memberId, "outdoor map matrix member is required")
end

---@class FieldRuntimePhysicalSwap
---@field coverage FieldCoverage? the finished window: nil while a covered transition is still staging it
---@field replacement boolean
---@field previous FieldCoverage?
---@field state "staging"|"prepared"|"committed"|"released"
---@field task table<string, unknown>? staged construction task, present only while `state` is `staging`
---@field matrixMemberId integer? destination matrix identity of a staged window
---@field anchorX integer? destination anchor cell of a staged window
---@field anchorZ integer? destination anchor cell of a staged window

---@param avatars table[]
local function validateAvatarConfig(avatars)
  assert(type(avatars) == "table" and #avatars > 0, "field actor index must contain avatars")
  local genders = {}
  for _, avatar in ipairs(avatars) do
    assert(type(avatar) == "table", "field actor avatar metadata must be a table")
    assert(type(avatar.id) == "string" and avatar.id ~= "", "field actor avatar id must be a non-empty string")
    assert(type(avatar.states) == "table", "field actor avatar states must be a visual-state map")
    assert(
      type(avatar.states.walking) == "number" and avatar.states.walking >= 0 and avatar.states.walking % 1 == 0,
      "field actor avatar walking state must be a compiled spriteId"
    )
    for state, spriteId in pairs(avatar.states) do
      assert(
        type(state) == "string" and type(spriteId) == "number" and spriteId >= 0 and spriteId % 1 == 0,
        "field actor avatar states must map visual states to compiled spriteIds"
      )
    end
    assert(PlayerData.GENDERS[avatar.gender] == true, "field actor avatar gender is unsupported")
    assert(genders[avatar.gender] == nil, "field actor index contains duplicate playable avatar genders")
    genders[avatar.gender] = true
  end
  for gender in pairs(PlayerData.GENDERS) do
    assert(genders[gender] == true, "field actor index has no avatar for player gender " .. gender)
  end
end

---@param avatars table[]
---@param gender integer
---@return table<string, unknown>
local function avatarForGender(avatars, gender)
  assert(PlayerData.GENDERS[gender] == true, "field player gender is unsupported")
  local match
  for _, avatar in ipairs(avatars) do
    if avatar.gender == gender then
      assert(match == nil, "compiled avatars contain duplicate playable gender")
      match = avatar
    end
  end
  return assert(match, "compiled avatars have no entry for player gender " .. gender)
end

-- The one actor lookup shared by movement collision and interaction
-- discovery: live occupancy for any map the actor manager holds (active or
-- frozen neighbor), and a read-only source event probe for any other logical
-- map, resident or preflight. The probe never publishes an actor map or
-- acquires an actor visual.
---@param mapId integer
---@param candidate FieldOccupancyCandidate
---@return FieldActorManager.Actor|FieldActorManager.ProbeResult|nil
function FieldRuntime:_actorAt(mapId, candidate)
  if self.actors:holdsMap(mapId) then
    return self.actors:getAt(mapId, candidate)
  end
  local residency = assert(self.residency, "inactive actor lookup requires logical residency")
  local runtimeMap = residency:mapForId(mapId) or residency:mapForPreflight(mapId)
  return self.actors:probeAt(runtimeMap, self.eventState, candidate)
end

---@param candidate FieldOccupancyCandidate
---@return string?
function FieldRuntime:_playerOccupantAt(candidate)
  local currentMap = self.runtimeMap
  local coverage = currentMap.coverage
  local targetMapId = currentMap.mapId
  if coverage then
    targetMapId = FieldZoneIdentity.logicalZoneAt(coverage, candidate.fieldX, candidate.fieldZ, currentMap.mapId)
      or currentMap.mapId
  end
  local occupant
  if self.actors:holdsMap(targetMapId) then
    occupant = self.actors:getCollisionAt(targetMapId, candidate)
  else
    occupant = self:_actorAt(targetMapId, candidate)
  end
  return occupant and occupant.actorId or nil
end

local function playerOccupancy(self)
  local function occupancy(candidate)
    return self:_playerOccupantAt(candidate)
  end
  return occupancy
end

-- The spawn surface at a declared spawn tile: the topmost walkable terrain
-- surface at the point, exactly the no-hint arrival rule of scripted warp
-- resolution (WarpSystem.directSurface). The historic nearest-world-Y-zero
-- choice served only the deleted (0,0) synthesis and selected the wrong floor
-- on vertically stacked maps.
local function spawnSurface(runtimeMap, localX, localZ)
  local x = localX + FieldCoordinates.TILE_CENTER_OFFSET
  local z = localZ + FieldCoordinates.TILE_CENTER_OFFSET
  local best
  for _, plate in ipairs(runtimeMap.terrain:candidatesAt(x, z)) do
    local sample = runtimeMap.terrain:sample(plate.id, x, z)
    if best == nil or sample.worldY > best.worldY then
      best = sample
    end
  end
  assert(best, string.format("spawn tile (%d,%d) has no walkable terrain surface", localX, localZ))
  return best
end

-- Compose the current logical context with the session-owned physical world.
-- Cached loader entries remain logical-only; this view is disposable and never
-- releases either collaborator.
local function composePhysicalMap(logicalMap, coverage)
  if not coverage then
    return logicalMap
  end
  local runtimeMap = {}
  for key, value in pairs(logicalMap) do
    runtimeMap[key] = value
  end
  runtimeMap.logicalMap = logicalMap
  runtimeMap.coverage = coverage
  function runtimeMap.release() end
  function runtimeMap.probePhysicalCell(_, fieldX, fieldZ, context)
    return coverage:probe(fieldX, fieldZ, context)
  end
  function runtimeMap.projectPhysicalPoint(_, fieldX, fieldZ, cellKey, sourceSurfaceId)
    return coverage:project(fieldX, fieldZ, cellKey, sourceSurfaceId)
  end
  function runtimeMap.updateAnimated()
    coverage:updateAnimated()
  end
  function runtimeMap.syncPhysicalFields()
    runtimeMap.fieldRegion = coverage.region
    runtimeMap.collision = coverage.region.collision
    runtimeMap.terrain = coverage.region.terrain
    runtimeMap.terrainDependencyHash = coverage.terrainDependencyHash
    runtimeMap.coordinateOrigin = { x = coverage.origin.x, z = coverage.origin.z }
    runtimeMap.physicalOrigin = coverage.origin
    -- The composed terrain and permission owners were just replaced: a runtime
    -- projection the field installed over them re-installs over these.
    if runtimeMap.reprojectFieldGeometry ~= nil then
      runtimeMap.reprojectFieldGeometry()
    end
  end
  runtimeMap:syncPhysicalFields()
  return runtimeMap
end

---@param fieldNow fun(): { month: integer, day: integer } the frozen field-clock reader
---@return table<string, unknown>
local function defaultWeatherClock(fieldNow)
  local function today()
    local now = fieldNow()
    return { month = now.month, day = now.day }
  end
  local function hasPenalty()
    return false
  end
  return {
    today = today,
    hasPenalty = hasPenalty,
  }
end

local function closestSurface(runtimeMap, localX, localZ, savedY)
  local best
  local bestDistance
  for _, plate in
    ipairs(
      runtimeMap.terrain:candidatesAt(
        localX + FieldCoordinates.TILE_CENTER_OFFSET,
        localZ + FieldCoordinates.TILE_CENTER_OFFSET
      )
    )
  do
    local sample = runtimeMap.terrain:sample(
      plate.id,
      localX + FieldCoordinates.TILE_CENTER_OFFSET,
      localZ + FieldCoordinates.TILE_CENTER_OFFSET
    )
    local distance = math.abs(sample.worldY - savedY)
    if best == nil or distance < bestDistance then
      best, bestDistance = sample, distance
    end
  end
  return assert(best, "saved coordinate has no walkable terrain surface")
end

-- An outdoor destination map loads with no collision/terrain at all until
-- physical coverage composes over it (FieldMapLoader splits outdoor scenes
-- this way so a bare load never pays for a physical window the caller might
-- discard). `composeMap` is a no-op for non-outdoor scenes, so this runs
-- unconditionally; every FieldCoordinates/terrain lookup below runs only
-- after the composed map is in hand.
---@param game table<string, unknown>
---@param mapLoader FieldMapLoader
---@param composeMap fun(logicalMap: RuntimeFieldMap, position: { fieldX: integer, fieldZ: integer }): RuntimeFieldMap
---@return RuntimeFieldMap, { fieldX: integer, fieldZ: integer, surfaceId: integer, facing: FieldDirection, worldY: number }
local function loadGameLocation(game, mapLoader, composeMap)
  if game.schema == GameSave.SCHEMA then
    local runtimeMap = mapLoader:load(game.mapId)
    runtimeMap = composeMap(runtimeMap, { fieldX = game.fieldX, fieldZ = game.fieldZ })
    local localX, localZ = FieldCoordinates.fieldToLocal(runtimeMap, game.fieldX, game.fieldZ)
    local surface
    if
      game.terrainDependencyHash == runtimeMap.terrainDependencyHash
      and runtimeMap.terrain:contains(
        game.surfaceId,
        localX + FieldCoordinates.TILE_CENTER_OFFSET,
        localZ + FieldCoordinates.TILE_CENTER_OFFSET
      )
    then
      surface = runtimeMap.terrain:sample(
        game.surfaceId,
        localX + FieldCoordinates.TILE_CENTER_OFFSET,
        localZ + FieldCoordinates.TILE_CENTER_OFFSET
      )
    else
      surface = closestSurface(runtimeMap, localX, localZ, game.worldY)
    end
    return runtimeMap,
      {
        fieldX = game.fieldX,
        fieldZ = game.fieldZ,
        surfaceId = surface.surfaceId,
        facing = game.facing,
        worldY = surface.worldY,
      }
  end

  assert(type(game.location) == "table", "finalized game location is required")
  local runtimeMap = mapLoader:load(game.location.mapSymbol)
  -- The global position is plain origin arithmetic (no collision lookup),
  -- so it is always safe to compute before composing physical coverage.
  local fieldX = runtimeMap.coordinateOrigin.x + game.location.fieldX
  local fieldZ = runtimeMap.coordinateOrigin.z + game.location.fieldZ
  runtimeMap = composeMap(runtimeMap, { fieldX = fieldX, fieldZ = fieldZ })
  -- Composing may have replaced coordinateOrigin with the physical window's
  -- own origin; re-derive local coordinates against it rather than reusing
  -- game.location's pre-compose local coordinates.
  local localX, localZ = FieldCoordinates.fieldToLocal(runtimeMap, fieldX, fieldZ)
  local surface = spawnSurface(runtimeMap, localX, localZ)
  return runtimeMap,
    {
      fieldX = fieldX,
      fieldZ = fieldZ,
      surfaceId = surface.surfaceId,
      facing = game.location.facing,
      worldY = surface.worldY,
    }
end

-- Acquires the runtime map loader, its preparation worker, and the session
-- image owner. A prepared entry moves its already-staged loader, queue,
-- and image owner in before the initial map acquisition, so the first load
-- hits the resident destination instead of rebuilding it: the opening
-- bedroom on the New Game route, the saved map on the Continue route (plus
-- any prepared outdoor physical coverage, adopted instead of rebuilt).
-- Without one, presentation mode owns one asset-preparation worker and one
-- image pool for the runtime lifetime (a headless runtime leaves both nil
-- and starts no thread); both are built before the map loader so scene
-- loading can route mesh CPU work and texture ownership through them. Kept
-- outside the asset-loading phase to keep that closure under the upvalue limit.
---@param runtime FieldRuntime
---@param cacheFs table<string, unknown>
---@param world table<string, unknown>?
---@param loadOptions FieldRuntimeOptions?
---@return FieldMapLoader mapLoader
---@return table<string, unknown> assetPreparation
---@return ImageAssetPool? imageAssets
---@return table<string, unknown> decoded
---@return table<string, unknown>? preparedCoverage staged outdoor coverage, adopted once by initial map composition
local function acquireMapLoader(runtime, cacheFs, world, loadOptions)
  assert(loadOptions and loadOptions.assetRuntime, "the field runtime requires the selected CPU runtime")
  local assetRuntime = loadOptions.assetRuntime
  assert(assetRuntime.cacheFs == cacheFs, "the field runtime requires the selected runtime over its generated view")
  local preparedTransfer = loadOptions.preparedEntry
  if preparedTransfer ~= nil then
    local claimed
    if preparedTransfer.savedTarget ~= nil then
      local game = assert(runtime.game, "a prepared continue entry requires its saved game")
      local mapId = assert(game.mapId, "a prepared continue entry requires the saved map id")
      claimed = preparedTransfer:claim({
        versionId = runtime.versionId,
        mapId = mapId,
        fieldX = game.fieldX,
        fieldZ = game.fieldZ,
      })
    else
      local opening = assert(runtime.game.location, "a prepared field entry requires a finalized new-game location")
      claimed = preparedTransfer:claim({ versionId = runtime.versionId, mapSymbol = opening.mapSymbol })
    end
    return assert(claimed.mapLoader, "a prepared field entry carries its loader"),
      assert(claimed.assetPreparation, "a prepared field entry carries its queue"),
      claimed.imageAssets,
      assert(claimed.decoded, "a prepared field entry carries its decoded owner"),
      claimed.coverage
  end
  local queue = assetRuntime.preparationQueue
  local decoded = assetRuntime.decoded
  local imageAssets
  if runtime.presentation then
    -- The session image owner borrows the selected queue and decoded owner:
    -- one presented session realizes GPU images, never a second CPU owner.
    imageAssets = ImageAssetPool.new(cacheFs, { queue = queue, decoded = decoded })
  end
  local function acquireResidentSource(reference)
    return queue:acquireSource(reference)
  end
  local loader = FieldMapLoader.new(cacheFs, world, {
    sceneLoader = runtime.presentation and MapSceneLoader or nil,
    neighborLoader = runtime.presentation and NeighborRing or nil,
    assetPreparation = queue,
    decoded = decoded,
    acquireSource = acquireResidentSource,
    imageAssets = imageAssets,
    derivedAssets = runtime.derivedAssets,
  })
  return loader, queue, imageAssets, decoded
end

-- The six `_load` boot phases below are ordinary FieldRuntime methods rather
-- than nested closures inside one function: nesting them once pushed the
-- shared boot-scoped locals (cacheFs, fontDef, composeCurrentMap, ...) close
-- to LuaJIT's 60-upvalue-per-function limit. Each phase instead takes a
-- `boot` table holding those boot-scoped values explicitly.

-- Trusted published cache inputs are loaded before any field owner is published.
-- Whole-payload validation stays with the producer pipeline and explicit audit.
---@param boot table<string, unknown>
---@param loadOptions FieldRuntimeOptions?
function FieldRuntime:_loadRuntimeAssets(boot, loadOptions)
  boot.cacheFs = assert(
    loadOptions ~= nil and loadOptions.cacheFs,
    "the field runtime requires the selected epoch's installed generated view"
  )
  self.cacheFs = boot.cacheFs
  self._partyPrefetchManifests = {}
  -- The compiled actor index carries the runtime-facing actor configuration
  -- (avatars + variable-sprite policy); a missing runtime block is a stale
  -- or foreign cache and fails the boot loudly.
  local actorIndex = assert(
    boot.cacheFs:loadLua(FieldActorCache.indexPath()),
    "field actor index missing -- run `scripts/buildcache.sh` first"
  )
  assert(
    actorIndex.runtime and actorIndex.runtime.avatars and actorIndex.runtime.variableSprites,
    "field actor index has no runtime configuration"
  )
  self.actorConfig = actorIndex.runtime
  boot.actorIndex = actorIndex
  validateAvatarConfig(self.actorConfig.avatars)
  -- The player-data validation context: the generated field font charmap
  -- and the imported dialogue frame-index set, loaded once and injected
  -- into fresh-session construction and the save store (the same pattern
  -- as the compiled avatar set). The field-UI class is a required runtime
  -- asset: its manifest is the authority for which frame indexes resolve.
  boot.fontDef = FieldFontLoader.load(boot.cacheFs)
  self.fontDef = boot.fontDef
  boot.uiManifest = assert(
    boot.cacheFs:loadLua(FieldUiAssetCache.manifestPath()),
    "field UI cache is cold -- run `scripts/buildcache.sh` first"
  )
  assert(
    type(boot.uiManifest) == "table" and boot.uiManifest.schema == FieldUiAssetCache.SCHEMA,
    "field UI manifest is invalid"
  )
  -- The window-style catalogue is composed per runtime from the generated
  -- manifest: the production-owned built-in styles, immutable from then on.
  self.windowStyles = FieldWindowStyles.new(boot.uiManifest)
  self.uiManifest = boot.uiManifest
  -- The compiled field-entry class carries the map-name banner skins, their
  -- text palettes, and the strict map-to-style eligibility projection the
  -- transient area-name banner consumes.
  self.fieldEntryManifest = FieldEntryAssetCache.loadManifest(boot.cacheFs)
  local frameIndexes = {}
  for frame = 0, boot.uiManifest.dialogueFrames.count - 1 do
    frameIndexes[frame] = true
  end
  boot.playerDataContext = {
    charmap = boot.fontDef.charmap,
    frameIndexes = frameIndexes,
  }
  self.playerDataContext = boot.playerDataContext
  -- The world catalog is evaluated once per boot: a prepared entry already
  -- staged its loader over the same immutable metadata, so the runtime
  -- borrows the staged loader's world instead of evaluating a second copy.
  -- Table identity differs from a fresh evaluation but the content is the
  -- same published artifact, and every consumer below only reads it.
  local preparedTransfer = loadOptions ~= nil and loadOptions.preparedEntry or nil
  if preparedTransfer == nil then
    boot.world =
      assert(boot.cacheFs:loadLua(MapAssetCache.worldPath()), "world.lua missing -- run `scripts/buildcache.sh` first")
  end
  local profiles = assert(
    boot.cacheFs:loadLua(CAMERA_PROFILES_PATH),
    "field camera cache is cold -- run `scripts/buildcache.sh` first"
  )
  assert(profiles.schema == FieldCameraCache.SCHEMA, "unsupported field camera cache")
  self.cameraProfiles = profiles.profiles

  -- The weather catalog (fog presets and ordered override rules) and the
  -- follower interaction catalog are trusted published artifacts: presence
  -- through the ready cache path is sufficient, and the producer pipeline
  -- plus explicit audit own whole-catalog validation.
  local weatherCatalog = assert(
    boot.cacheFs:loadLua(FieldWeatherCache.catalogPath()),
    "field weather cache is cold -- run `scripts/buildcache.sh` first"
  ) --[[@as FieldWeatherCache.Catalog]]
  self.weatherCatalog = weatherCatalog
  local followerInteractionCatalog = assert(
    boot.cacheFs:loadLua(FollowerInteractionCache.catalogPath()),
    "follower interaction catalog is missing -- run `scripts/buildcache.sh` first"
  )
  self.followerInteractionCatalog = followerInteractionCatalog
  -- The mon catalog behind the live party: loaded once per runtime
  -- through the ready cache path, before service construction.
  -- The shared item catalog loads beside it and is retained
  -- for later Bag composition. Screens and scripts borrow the service,
  -- never the catalogs directly.
  local monRoot = MonCache.loadCatalog(boot.cacheFs)
  self.itemCatalog = ItemCatalog.new(ItemCache.loadCatalog(boot.cacheFs))
  self.martCatalog = MartCache.loadCatalog(boot.cacheFs)
  -- The compiled care catalog carries the source breeding tables the Day Care
  -- resolves eggs against: the PMS egg-species table, the personal egg-move
  -- list, and the source incense pairs.
  self.careCatalog = PokemonCareCache.loadCatalog(boot.cacheFs)
  self.monCatalog = MonCatalog.new(monRoot, self.itemCatalog)
  self.monLanguage = monRoot.version.language
  boot.monRoot = monRoot
  self.fieldEntranceIndicatorAsset, self.fieldEntranceIndicator = FieldEntranceIndicatorRuntime.load(boot.cacheFs)
  self.fieldEmoteModels, self.followerReactionTicks =
    FieldActorEmoteRuntime.load(boot.cacheFs, self.fieldEntranceIndicatorAsset.effects)
  self.fieldEffectAssets = self.fieldEntranceIndicatorAsset
  local terrainEffects = {
    tall_grass = self.fieldEntranceIndicatorAsset.effects.tall_grass,
    very_tall_grass = self.fieldEntranceIndicatorAsset.effects.very_tall_grass,
    trainer_reveal = self.fieldEntranceIndicatorAsset.effects.trainer_reveal,
    apricorn_regrowth = self.fieldEntranceIndicatorAsset.effects.apricorn_regrowth,
  }
  self.fieldTerrainEffectController = require("libs.hgss.src.world.FieldTerrainEffectController").new({
    effects = terrainEffects,
    modelFactory = require("libs.hgss.src.presentation.FieldTerrainEffectModelFactory").new(),
  })
  self.fieldReflections = require("libs.hgss.src.world.FieldReflections").new()

  -- A prepared New Game entry moves its already-staged loader, queue, and
  -- image owner in before the initial map acquisition, so the first load
  -- hits the resident bedroom instead of rebuilding it. Without one,
  -- presentation mode owns one asset-preparation worker and one session
  -- image owner for the runtime lifetime (a headless runtime leaves both
  -- nil and starts no thread); they are constructed before the map loader
  -- so scene loading can route mesh CPU work and texture ownership
  -- through them.
  self.mapLoader, self.assetPreparation, self.imageAssets, self.decoded, self.preparedCoverage =
    acquireMapLoader(self, boot.cacheFs, boot.world, loadOptions)
  boot.world = assert(self.mapLoader.world, "the field map loader carries the selected world catalog")
  -- The borrowable form of the selected runtime's source boundary: every
  -- compact runtime reader of this field (audio, messages, collision) borrows
  -- resident bytes through it.
  local preparation = assert(self.assetPreparation, "the field runtime requires the selected preparation queue")
  local function acquireSource(reference)
    return preparation:acquireSource(reference)
  end
  self.acquireSource = acquireSource

  -- Structural outdoor check: matrix membership comes from the world
  -- catalog and holds before (and without) visual realization.
  local function hasMatrixMembership(mapId)
    local byId = self.mapLoader.world.byId
    local maps = self.mapLoader.world.maps
    if type(byId) ~= "table" or type(maps) ~= "table" then
      return false
    end
    local mapIndex = byId[mapId]
    local mapRecord = type(mapIndex) == "number" and maps[mapIndex] or nil
    return type(mapRecord) == "table" and type(mapRecord.matrix) == "table"
  end

  -- Initial boot has no live source owner to protect. It is the only path
  -- allowed to publish a newly created initial coverage. A Continue entry
  -- staged its outdoor coverage across the loading screen: adopting the
  -- prepared owner instead of rebuilding it finishes no synchronous work
  -- at commit, and the staged position was validated at claim time.
  local function initialMap(logicalMap, position)
    if logicalMap.scene.type ~= "outdoor" then
      return logicalMap
    end
    assert(not self.physicalCoverage, "initial physical coverage already exists")
    local prepared = self.preparedCoverage
    if prepared ~= nil then
      self.preparedCoverage = nil
      self.physicalCoverage = prepared
    else
      self.physicalCoverage = self.mapLoader:createPhysicalCoverage(logicalMap, position)
    end
    return composePhysicalMap(logicalMap, self.physicalCoverage)
  end
  boot.composeInitialMap = initialMap

  -- Logical zone changes reuse the committed owner. A matrix mismatch here
  -- indicates that a logical seam was routed through the wrong boundary.
  -- Outdoor-ness is structural matrix membership, not visual readiness:
  -- a scene-less outdoor halo still gets the shared physical window so
  -- permission, projection, and camera math keep working.
  local function currentMap(logicalMap, coverage)
    if not hasMatrixMembership(logicalMap.mapId) then
      return logicalMap
    end
    coverage = coverage or assert(self.physicalCoverage, "current outdoor coverage is required")
    assert(
      mapMatrixMemberId(self, logicalMap) == coverage.matrixMemberId,
      "logical outdoor map does not belong to the current physical matrix"
    )
    return composePhysicalMap(logicalMap, coverage)
  end
  boot.composeCurrentMap = currentMap

  -- A live warp receives an explicit ownership record. The replacement is
  -- transition-owned until commit and never mutates physicalCoverage here.
  local function preparedMap(logicalMap, position)
    if logicalMap.scene.type ~= "outdoor" then
      return logicalMap, nil
    end
    local matrixMemberId = mapMatrixMemberId(self, logicalMap)
    local physical = self:_stagePhysicalCoverage(logicalMap, position, matrixMemberId)
    local ok, runtimeMap = pcall(composePhysicalMap, logicalMap, physical.coverage)
    if not ok then
      if physical.replacement then
        physical.coverage:release()
        physical.state = "released"
      end
      error(runtimeMap, 0)
    end
    return runtimeMap, physical
  end
  boot.composePreparedMap = preparedMap
end

-- Restore the entry record and establish the initial map, player, and actor owners.
---@param boot table<string, unknown>
function FieldRuntime:_loadInitialWorld(boot)
  -- A loaded game arrives normalized through the save store, so the runtime
  -- trusts its envelope and restores each nested domain directly. Only a
  -- finalized new game still validates, through the player-data owner.
  local entryGame
  if self.game.schema == GameSave.SCHEMA then
    entryGame = self.game
    assert(entryGame.versionId == self.versionId, "loaded game belongs to another version")
    -- The saved coin balance is a strict present field of the canonical
    -- profile: its owner refuses a stored value outside the source range here
    -- instead of the runtime clamping it into a plausible wallet.
    local savedProfile = entryGame.playerData and entryGame.playerData.profile
    assert(type(savedProfile) == "table", "a loaded game carries its canonical player profile")
    PlayerData.validateCoinBalance(savedProfile)
  else
    assert(self.game.playerData, "finalized game player data is required")
    local validPlayerData, playerDataErr = PlayerData.validate(self.game.playerData, boot.playerDataContext)
    assert(validPlayerData, "finalized game player data is invalid: " .. tostring(playerDataErr))
    self.game.playerData = validPlayerData
  end
  boot.loadedGame = entryGame
  boot.activeGame = entryGame or self.game
  self.savePublished = entryGame ~= nil
  -- The gym mechanism union and the follower inhibit bit are saved owners: a
  -- Continue restores the settled union here, and the dynamic terrain plate it
  -- implies is projected over the loaded map before the entry position is
  -- sampled, so a settled lift's height is the first height the player holds.
  -- A saved record always carries both buckets (v14 is strict); a finalized
  -- new-game candidate that carries neither starts from the same initial
  -- owners NewGame composes.
  local function entryBucket(name)
    if entryGame ~= nil then
      return assert(boot.activeGame[name], "a saved game carries its " .. name .. " bucket")
    end
    return boot.activeGame[name]
  end
  self.gymMechanismState = GymMechanismState.restore(entryBucket("gymmick"))
  self.followingMonState = FollowingMonState.restore(entryBucket("followingMon"))
  -- The saved Battle Point wallet: a saved record always carries it (v18 is
  -- strict), and a finalized new-game candidate that carries none starts from
  -- its owner's initial balance.
  local BattlePointsState = require("libs.hgss.src.save.BattlePointsState")
  self.battlePoints = BattlePointsState.restore(entryBucket("battlePoints"))
  -- The walker bucket is additive beside the saved domains: a record that
  -- predates it (or a finalized new game) restores the empty stroll, while
  -- a present bucket must validate here or boot fails rather than losing
  -- the away companion. The active mon itself is revalidated through the
  -- composed mon service in _composeFieldServices.
  self.pokewalkerState = PokewalkerState.restore(boot.activeGame.pokewalker)
  self.gymMechanismGeometry = GymMechanismGeometry.new()
  local composeInitialMap = boot.composeInitialMap
  local function composeAndDecorateInitialMap(logicalMap, position)
    local runtimeMap = composeInitialMap(logicalMap, position)
    local mechanismState = self.gymMechanismState
    self.gymMechanismGeometry:restoreViolet(
      mechanismState:kind() == GymMechanismState.VIOLET and mechanismState:violetRaised() or false
    )
    self.gymMechanismGeometry:setBlackthornPlatforms(
      mechanismState:kind() == GymMechanismState.BLACKTHORN and mechanismState:blackthornPlatforms() or nil
    )
    self.gymMechanismGeometry:bindMap(runtimeMap)
    return runtimeMap
  end
  self.runtimeMap, self.entryLocation = loadGameLocation(boot.activeGame, self.mapLoader, composeAndDecorateInitialMap)
  self.mapLoader:protectMap(self.runtimeMap.mapId, true)

  self.playerData = boot.activeGame.playerData
  self.fieldTravel =
    FieldTravelState.new(assert(boot.activeGame.fieldTravel, "field travel state is required to enter the field"))
  self.fashionCase =
    FashionCaseState.new(assert(boot.activeGame.fashionCase, "Fashion Case state is required to enter the field"))
  local fieldX, fieldZ = self.entryLocation.fieldX, self.entryLocation.fieldZ
  local surfaceId, facing = self.entryLocation.surfaceId, self.entryLocation.facing
  self.player = FieldPlayer.new({
    currentMap = self.runtimeMap,
    fieldX = fieldX,
    fieldZ = fieldZ,
    surfaceId = surfaceId,
    facing = facing,
    occupancy = playerOccupancy(self),
  })
  self.input = FieldInput.new()
  local worldPoint = self.player:renderPosition()

  local profile = assert(
    self.cameraProfiles[self.runtimeMap.cameraType],
    "field camera cache has no camera type " .. self.runtimeMap.cameraType
  )
  self.camera = FieldCamera.new(profile, { initialTarget = worldPoint })
  local width, height = self.viewportWidth, self.viewportHeight
  self.viewport = FieldViewport.new(width, height, { mode = "expanded" })
  self:_updateCameraProjection()
  local restoredWorld = entryGame and entryGame.world
  boot.restoredAudio = entryGame and entryGame.audio
  self.restoredAudio = boot.restoredAudio
  self.eventState = entryGame and FieldEventState.new({ flags = restoredWorld.flags, vars = restoredWorld.variables })
    or self.game.worldState
  assert(self.eventState and self.eventState.serialize, "finalized game event state is required")
  boot.initialActorRestore = entryGame and restoredWorld.objects or nil
  boot.initialActorRestoreMapId = entryGame and entryGame.mapId or nil
  self.actorAssets = FieldActorDefinitionProvider.new(boot.cacheFs, boot.actorIndex)
  local runtime = self
  local function presenceSyncDeferred()
    local scripts = runtime.scripts
    if scripts == nil then
      return false
    end
    local scheduler = scripts.scheduler
    return scheduler ~= nil and scheduler:foregroundEnvironmentId() ~= nil
  end
  self.actors = FieldActorManager.new({
    assets = self.actorAssets,
    policy = { variableSprites = self.actorConfig.variableSprites },
    presenceSyncDeferred = presenceSyncDeferred,
  })

  -- The player's graphic is one more compiled actor visual: FieldPlayer
  -- keeps every bit of movement authority while the avatar transition owner
  -- selects which compiled visual presents it. Dynamic residency stays with
  -- FieldState; the simulation side holds no fixed avatar asset.
  self.avatar = avatarForGender(self.actorConfig.avatars, self.playerData.profile.gender)
  local initialAvatarState = "walking"
  if entryGame and entryGame.avatar then
    initialAvatarState = entryGame.avatar.state
  end
  self.playerAvatar = FieldPlayerAvatarState.new({
    capability = self.avatar,
    surfPresentation = self.fieldEffectAssets.effects.surf_attachment.presentation,
    initialState = initialAvatarState,
  })
  self.playerVisual = FieldPlayerVisual.new({
    player = self.player,
    spriteId = self.playerAvatar:currentSpriteId(),
    playerAvatar = self.playerAvatar,
  })

  -- Warp resolution is owned by WarpSystem through FieldTransition's
  -- default resolver: ordinary records follow the indexed path; scripted
  -- `direct` records carry global destination coordinates and resolve
  -- through their own branch. Fallible destination preparation runs before
  -- the commit, so a failed warp never touches current-map ownership.
  -- Door identity is semantic: the owning physical cell (outdoor) or the
  -- map's canonical resolver (indoor) answers with generated sound and
  -- role state whether or not presentation instances are attached.
  -- Headless and presentation production resolve semantic doors through
  -- that same owner; a live instance never falls back to semantic-only
  -- timing when generated roles exist.
end

-- Install the transition boundary while the runtime still owns boot rollback.
---@param boot table<string, unknown>
function FieldRuntime:_composeTransitions(boot)
  local doorAt
  local escalatorAt
  if self.presentation or self.runtimeMap.sceneRuntime or self.runtimeMap.scene then
    local function resolveDoorAt(runtimeMap, doorFieldX, doorFieldZ)
      -- A scene-less logical map carries no placements or collision:
      -- door identity is unknowable, so the warp resolves no door and
      -- the transition raises its unresolved-door failure rather than
      -- degrading to a plain fade or a synthetic open sound. Door-kind
      -- warps gate on source visual readiness before choreography, so
      -- this backstop only fires for hostless loaders.
      if runtimeMap.scene == nil and runtimeMap.sceneRuntime == nil then
        return nil
      end
      -- Outdoor maps resolve through the committed physical cell that
      -- owns the trigger coordinate; the cell's semantic resolver
      -- carries the generated sound and role state with or without
      -- live presentation instances.
      if runtimeMap.coverage then
        return runtimeMap.coverage:doorAt(runtimeMap, doorFieldX, doorFieldZ)
      end
      -- A bare outdoor load (the realized source visual a scene-less
      -- resident is replaced with before choreography) carries its
      -- scene but no composed coverage. It still resolves through the
      -- runtime-owned committed coverage, which owns the same canonical
      -- cells the composed path would have used; no semantic census is
      -- built here, the owning cell answers. Indoor maps never take
      -- this branch: without coverage they keep their map/scene owner.
      local scene = runtimeMap.scene
      if scene and scene.type == "outdoor" and self.physicalCoverage then
        return self.physicalCoverage:doorAt(runtimeMap, doorFieldX, doorFieldZ)
      end
      if runtimeMap.mapProps then
        return runtimeMap.mapProps:doorAt(runtimeMap, doorFieldX, doorFieldZ)
      end
      local sceneRuntime = runtimeMap.sceneRuntime
      if sceneRuntime and sceneRuntime.mapProps then
        return sceneRuntime.mapProps:doorAt(runtimeMap, doorFieldX, doorFieldZ)
      end
      return nil
    end
    local function resolveEscalatorAt(runtimeMap, escalatorFieldX, escalatorFieldZ)
      if runtimeMap.scene == nil and runtimeMap.sceneRuntime == nil then
        return nil
      end
      if runtimeMap.coverage then
        return runtimeMap.coverage:propAt(runtimeMap, escalatorFieldX, escalatorFieldZ)
      end
      -- Same bare-outdoor-load ownership as door lookup: the
      -- runtime-owned committed coverage answers through the owning
      -- cell's semantic resolver.
      local scene = runtimeMap.scene
      if scene and scene.type == "outdoor" and self.physicalCoverage then
        return self.physicalCoverage:propAt(runtimeMap, escalatorFieldX, escalatorFieldZ)
      end
      if runtimeMap.mapProps then
        return runtimeMap.mapProps:propAt(runtimeMap, escalatorFieldX, escalatorFieldZ)
      end
      local sceneRuntime = runtimeMap.sceneRuntime
      if sceneRuntime and sceneRuntime.mapProps then
        return sceneRuntime.mapProps:propAt(runtimeMap, escalatorFieldX, escalatorFieldZ)
      end
      return nil
    end
    doorAt = resolveDoorAt
    escalatorAt = resolveEscalatorAt
  end
  self.transition = self.worldSwapCoordinator:createTransition(
    self,
    doorAt,
    escalatorAt,
    function(_, sourceMap, warp, dynamicWarp, plan)
      local physical
      local ok, result = pcall(function()
        -- The plan is this destination's one arrival decision: resolution reads
        -- the runtime through the identity the warp record named and composes
        -- the destination window from those same coordinates, so no second
        -- walk of the destination warp can disagree with it.
        local function loadDestination(_, selector)
          return self.mapLoader:load(selector)
        end
        local function composeDestination(_, logicalMap, position)
          local composed, ownership = boot.composePreparedMap(logicalMap, position)
          physical = ownership
          return composed
        end
        return WarpSystem.resolveDestination({
          load = loadDestination,
          compose = composeDestination,
        }, sourceMap, warp, dynamicWarp, plan)
      end)
      if not ok then
        if physical and physical.replacement and physical.state == "prepared" then
          physical.coverage:release()
          physical.state = "released"
        end
        error(result, 0)
      end
      result.physical = physical
      return result
    end
  )
  self.transition.player = self.player
  self.transition.suppression = nil

  -- The production script screen-fade controller (fade_screen/wait_fade):
  -- composed unconditionally so every supported field script has it,
  -- regardless of presentation mode or scriptHosts injection. Rendering
  -- only reads its status().
  self.screenFade = FieldScriptScreenFade.new()
  self.scentTint = require("libs.hgss.src.transition.FieldScentTint").new()
  self.fishingHost = require("game.hgss.src.field.FieldFishingHost").new(self)
  -- The poison wobble composes unconditionally beside the other
  -- presentation-only source-frame effects; ticks start it, the
  -- source-frame pump advances it, and the field draw consumes it.
  self.poisonEffect = FieldPoisonEffect.new()

  -- Modal dialogue is pure and fixed-tick. Runtime layout needs only the
  -- compiled font definition; presentation later owns the atlas and drawing.
  -- The text-speed cadence is captured from the player options at
  -- construction, so an open request never queries options afterwards.
end

-- Compose the fixed-tick presentation and application hosts.
---@param boot table<string, unknown>
function FieldRuntime:_composeFieldUi(boot)
  -- Modal hosts compose beside the menu composition they serve; the
  -- callbacks below keep root-owned audio/menu/field-action policy behind
  -- the root while the coordinator owns the construction algorithm.
  local function buildAudio(cacheFs, restoredAudio)
    return self:_composeAudio(
      cacheFs,
      restoredAudio,
      assert(self.mapLoader, "audio composition borrows the staged map loader").world
    )
  end
  local function menuFactory(rememberedActionId)
    return self:_composeStartMenu(rememberedActionId)
  end
  local function fieldAction(actionId, request)
    return self:_admitFieldAction(actionId, request)
  end
  self.menuComposer:composeModalHosts(boot, {
    buildAudio = buildAudio,
    menuFactory = menuFactory,
    fieldAction = fieldAction,
  })
  -- Interaction discovery: the resolver is pure and consults the same
  -- live-or-probe actor lookup movement collision uses, so both agree about
  -- objects on a logical map that is not the active actor map; bound
  -- interactions run through the script client and the binding audit
  -- guarantees every interactable event is bound.
  self.messageProvider = FieldMessageProvider.new(boot.cacheFs, { acquireSource = self.acquireSource })
  -- Pin the Start Menu label bank for the field-runtime lifetime so menu
  -- composition stays deterministic and I/O-free after a successful boot.
  -- A missing bank fails the boot with the provider's typed error.
  local startMenuBank = require("libs.assets.src.MenuProtocol").START_MENU_MESSAGE_BANK
  local _, startMenuBankErr = self.messageProvider:acquireBank(startMenuBank)
  if startMenuBankErr ~= nil then
    error(startMenuBankErr, 0)
  end
  -- Pin the native section-name bank beside the Start Menu label bank: the
  -- transient area-name banner resolves one section label per request through
  -- this single held lease for the field lifetime, and the compiled manifest
  -- supplies style eligibility. A missing bank fails the boot with the
  -- provider's typed error.
  local SECTION_NAME_MESSAGE_BANK = 279
  local _, sectionNameBankErr = self.messageProvider:acquireBank(SECTION_NAME_MESSAGE_BANK)
  if sectionNameBankErr ~= nil then
    error(sectionNameBankErr, 0)
  end
  local function resolveSectionTitle(mapSectionNativeId)
    local template, titleErr = self.messageProvider:get(SECTION_NAME_MESSAGE_BANK, mapSectionNativeId)
    if template == nil then
      error(titleErr, 0)
    end
    return template.text
  end
  self.mapNameBanner = FieldMapNameBanner.new({
    styleByMapId = self.fieldEntryManifest.bannerStyleByMapId,
    resolveTitle = resolveSectionTitle,
  })
  -- The closed HUD slides both ways along one shared offset; its travel clears
  -- the wider of the right-edge shortcut cluster and the bottom-left MENU box.
  self.shortcutSlide =
    FieldShortcutSlide.new(FieldPresentationResources.closedHudSlideDistance(self.uiManifest, self.fontDef))
  local function actorAt(mapId, candidate)
    return self:_actorAt(mapId, candidate)
  end
  local function targetMapAt(x, z, currentMap)
    local coverage = currentMap.coverage
    if not coverage then
      return currentMap
    end
    local targetMapId = FieldZoneIdentity.logicalZoneAt(coverage, x, z, currentMap.mapId) or currentMap.mapId
    if targetMapId == currentMap.mapId then
      return currentMap
    end
    local targetMap = assert(self.residency):mapForId(targetMapId)
    return assert(targetMap, "reachable interaction target is not resident")
  end
  self.interactionResolver = FieldInteractionResolver.new({
    actorAt = actorAt,
    targetMapAt = targetMapAt,
    eventState = self.eventState,
  })

  -- The production audio composition lives in _composeAudio, keeping its
  -- module collaborators out of this already large UI-composition phase
  -- near LuaJIT's 60-upvalue-per-function limit.
  -- The field-script platform (the script override system): registry over
  -- the compiled cache + data/scripts/overrides, composition, mechanical
  -- bindings, scheduler, and interaction client. A resumed save reattaches
  -- its script bucket.
  -- The override files live in the repo tree outside the LÖVE source dir,
  -- so the loader reads them through the io-backed repo filesystem.
  -- The live mon service: constructed once per runtime from the
  -- canonical bucket (the normalized continue record, or the unpublished
  -- new-game bucket) and the HGSS player/version policy. A failed
  -- restore propagates before any field state publishes. The met
  -- location resolves from the active map and the met date from the
  -- host clock at creation time.
end

-- One mon-service construction path: the live party and the ending's detached
-- healing copy are the same owner over different buckets and the same
-- catalogs, policy and met context.
---@param bucket table<string, unknown>
---@param charmap table<string, unknown>
---@param mapSection fun(): integer
---@param date fun(): { year: integer, month: integer, day: integer }
---@return table<string, unknown>
function FieldRuntime:_newMonService(bucket, charmap, mapSection, date)
  return HgssMonService.new({
    catalog = self.monCatalog,
    bucket = bucket,
    profile = self.playerData.profile,
    game = self.versionId,
    language = self.monLanguage,
    charmap = charmap,
    mapSection = mapSection,
    date = date,
    dex = assert(self.dexKnowledge, "the mon service needs the composed dex knowledge"),
    stats = assert(self.gameStats, "the mon service needs the composed statistics owner"),
  })
end

-- Bind the live mon, Bag, follower, and script services.
---@param boot table<string, unknown>
function FieldRuntime:_composeFieldServices(boot)
  local monBucket = boot.loadedGame and boot.loadedGame.mons
    or assert(self.game.mons, "finalized game mons bucket is required")
  local function monMetMapSection()
    local currentMap = self.session and self.session.currentMap or self.runtimeMap
    local nativeId = currentMap and currentMap.mapSectionNativeId or nil
    assert(
      type(nativeId) == "number" and nativeId % 1 == 0 and nativeId >= 0,
      "mon met location requires the active native map section"
    )
    return nativeId
  end
  local function monMetDate()
    local now = self.localClock:nowLocal()
    return { year = now.year, month = now.month, day = now.day }
  end
  self:_composePokedex(
    boot.loadedGame,
    assert(boot.monRoot, "mon catalog root is required for dex knowledge"),
    boot.cacheFs
  )
  self:_composeGameStats(boot.loadedGame, assert(boot.monRoot, "mon catalog root is required for game stats"))
  self:_composeEasyChat(boot.loadedGame, boot.cacheFs)
  self.monService = self:_newMonService(monBucket, boot.fontDef.charmap, monMetMapSection, monMetDate)
  -- The away companion rides in the walker bucket, not the PC boxes: once
  -- the mon service exists, its complete record validates through the same
  -- catalog context before the field publishes.
  local walkerBucket = assert(self.pokewalkerState, "field boot restores the walker bucket before services"):capture()
  if walkerBucket.active ~= nil then
    walkerBucket.active.mon = self.monService:validateStoredMon(walkerBucket.active.mon)
    self.pokewalkerState:replace(walkerBucket)
  end
  -- The field Pokémon picture window (452/453) borrows the generated portrait
  -- family and publishes its sighting through the one dex owner.
  self:_composeMonPictureWindow(boot.cacheFs)
  self.sysInfo = SysInfoState.new(
    boot.loadedGame and boot.loadedGame.sysInfo
      or assert(boot.activeGame.sysInfo, "finalized game sysInfo bucket is required")
  )
  -- The recorded League history: a save without the bucket is the source's
  -- missing history chunk, which records nothing until the next clear.
  local hallOfFameBucket = boot.loadedGame ~= nil and boot.loadedGame.hallOfFame or nil
  if hallOfFameBucket == nil and boot.loadedGame == nil and boot.activeGame ~= nil then
    hallOfFameBucket = boot.activeGame.hallOfFame
  end
  self.hallOfFame = HallOfFameState.restore(hallOfFameBucket)
  self.mailbox = Mailbox.new(
    boot.loadedGame and boot.loadedGame.mailbox
      or assert(boot.activeGame.mailbox, "finalized game mailbox bucket is required"),
    { catalog = self.monCatalog, charmap = boot.fontDef.charmap }
  )
  self.photoAlbum = PhotoAlbum.new(
    boot.loadedGame and boot.loadedGame.photoAlbum
      or assert(boot.activeGame.photoAlbum, "finalized game photo album bucket is required"),
    { monCatalog = self.monCatalog }
  )
  -- The overworld poison step phase restores from the loaded bucket and
  -- falls back to the finalized game (pre-poison saves resume on phase
  -- zero through the same default the finalized record carries).
  self.fieldPoison = FieldPoison.restore(
    FieldPoisonSave.restore(
      boot.loadedGame and boot.loadedGame.fieldPoison
        or assert(boot.activeGame.fieldPoison, "finalized game field poison bucket is required")
    )
  )
  -- The walking-friendship phase restores beside the poison counter:
  -- pre-friendship saves resume on phase zero through the same default
  -- the finalized record carries.
  self.fieldFriendship = FieldFriendship.restore(
    FieldFriendshipSave.restore(
      boot.loadedGame and boot.loadedGame.fieldFriendship
        or assert(boot.activeGame.fieldFriendship, "finalized game field friendship bucket is required")
    )
  )
  self:_composePokegear(boot.loadedGame, boot.cacheFs)
  self:_composePokegearFeature(boot)
  self:_composeBag(boot.activeGame, boot.loadedGame)
  -- The one live berry pot owner composes beside the Bag and stats it
  -- transacts against, restored from the admitted record's required
  -- bucket; no clock sample is taken until the pots application opens.
  local BerryPots = require("libs.hgss.src.field.BerryPots")
  local potGame = boot.loadedGame or boot.activeGame
  assert(potGame ~= nil, "field boot requires an admitted game record for berry pots")
  self.berryPots = BerryPots.new(
    assert(potGame.berryPots, "the admitted game record carries its berry pot bucket"),
    assert(self.bagService, "berry pots compose after the live Bag"),
    assert(self.gameStats, "berry pots compose after the live stats owner")
  )
  -- Encounter and trainer data load once during boot from the same cache:
  -- a missing or invalid payload fails the boot instead of leaving
  -- the battle owners absent. The roamer owner reads the source roamer graph
  -- from the same compiled catalog the encounter service consumes.
  local compiledEncounters = BattleDataCache.loadEncounters(boot.cacheFs)
  self:_composeBattleState(
    boot.loadedGame,
    assert(boot.monRoot, "mon catalog root is required for battle state"),
    boot.world,
    compiledEncounters
  )
  self:composeEncounters(compiledEncounters)
  -- The admitted record is chosen once (loaded game, else the new-game
  -- candidate); its current-schema safari and pokeathlon buckets are
  -- required at this restore boundary. Initialization lives only in
  -- the named migrations and new-game constructors, never as a silent
  -- runtime fallback that would turn a missing bucket into empty state.
  local admittedGame = boot.loadedGame or boot.activeGame
  assert(admittedGame ~= nil, "field boot requires an admitted game record")
  local SafariZone = require("libs.hgss.src.field.SafariZone")
  local safariBucket = assert(admittedGame.safari, "the admitted game record carries its safari bucket")
  local safariData = self._encounterCatalog:safariData()
  self.safariZone = SafariZone.new({
    saved = safariBucket,
    encounterData = { areas = safariData.areas },
    objectData = safariData.objects --[[@as table<integer, table<string, unknown>>]],
    trainerId = self.playerData.profile.trainerId,
  })
  self.safariObjectData = safariData.objects
  local PokeathlonSave = require("libs.hgss.src.save.PokeathlonSave")
  local pokeathlonBucket = assert(admittedGame.pokeathlon, "the admitted game record carries its pokeathlon bucket")
  self.pokeathlonSave = PokeathlonSave.restore(pokeathlonBucket)
  self.pokeathlonTeams = self._encounterCatalog:pokeathlonTeams()
  -- The one transient bug-contest owner slot: no session owns the
  -- field until the reception script admits one through
  -- beginBugContest. The save gate reads exactly this slot.
  self.bugContest = nil
  self.bugContestScriptHost = require("game.hgss.src.field.BugContestScriptHost").new(self)
  self.safariScriptHost = require("game.hgss.src.field.SafariScriptHost").new(self)
  self:composeTrainers(BattleDataCache.loadTrainers(boot.cacheFs))
  local martBucket = boot.loadedGame and boot.loadedGame.mart
    or assert(self.game.mart, "finalized game mart bucket is required")
  self.martService = MartService.new({
    profile = self.playerData.profile,
    bag = self.bagService,
    itemCatalog = self.itemCatalog,
    catalog = self.martCatalog,
    bucket = martBucket,
  })
  self:_composeMart(boot)
  self:_composeBank()
  self:_processApricornDate(self.localClock:nowLocal())
  -- The one ordered daily/lottery owner: the field's day handlers over the
  -- calendar observation the incoming-call manager already took, plus the
  -- source lottery the radio-tower script drives. Composed before the script
  -- platform so its commands resolve it as their injected service.
  local FieldDailyEvents = require("game.hgss.src.field.FieldDailyEvents")
  local function regrowApricorns(date)
    self:_processApricornDate(date)
  end
  local function dailyHasPenalty()
    local clock = self.weatherClock
    if clock == nil or type(clock.hasPenalty) ~= "function" then
      return false
    end
    return clock:hasPenalty() == true
  end
  self.dailyEvents = FieldDailyEvents.new({
    world = self.eventState,
    state = self.pokegearState,
    mons = self.monService,
    mart = self.martService,
    calls = self.incomingCalls,
    random = self.pokegearRandom,
    safari = self.safariZone,
    regrowApricorns = regrowApricorns,
    hasPenalty = dailyHasPenalty,
  })
  -- The one following-mon controller: derived follower presentation over
  -- the live party, driven once per fixed tick after the session update.
  -- The player accessor tracks warp rebinds, so the controller never holds
  -- a stale player across map swaps. The map accessor reads the live
  -- session map first (the exact metadata behind the actor/player map)
  -- and falls back to the loader's resident logical maps; it never
  -- reaches producer data.
  local function currentPlayer()
    return self.player
  end
  local function currentMap(mapId)
    local current = self.session and self.session.currentMap or self.runtimeMap
    if current and current.mapId == mapId then
      return current
    end
    return self.mapLoader:get(mapId)
  end
  -- The mechanism reads the session player once it resumes and the boot
  -- player before the first map binds, so its own lookup stays separate
  -- from the follower's map-only player view.
  local function currentMechanismPlayer()
    return self.session ~= nil and self.session.player or self.player
  end
  -- The camera object is replaced on every world swap while the mechanism
  -- survives, so the mechanism resolves it per activation like the player.
  local function currentMechanismCamera()
    return self.session ~= nil and self.session.camera or self.camera
  end
  local function currentForegroundScriptId()
    return self.scripts ~= nil and self.scripts.scheduler:foregroundScriptId() or nil
  end
  -- The candle commands read the source script environment's
  -- engaged-trainer attribute. The trainer engagement owner is composed
  -- after this mechanism, so the attribute reads the live owner on demand.
  local function engagedTrainerActor()
    local engagement = self.trainerEncounter
    return engagement ~= nil and engagement:engagedActor() or nil
  end
  local function hasLiveBadge(key)
    return PlayerProgression.new(self.playerData.profile):hasBadge(key)
  end
  local function drawWorldRandomInt(maxExclusive)
    local scripts = self.scripts
    local rng = scripts ~= nil and scripts.worldState ~= nil and scripts.worldState.rng or nil
    assert(type(rng) == "table", "vermilion placement draws from the world random stream")
    return rng:nextInt(maxExclusive)
  end
  -- The one follower-transition owner: composed before the following-mon
  -- controller so the controller can hold it as its required
  -- recall-transition collaborator.
  self:_composeFollowerTransition(boot.cacheFs)
  self.followingMon = FollowingMonController.new({
    service = self.monService,
    catalog = self.monCatalog,
    actors = self.actors,
    playerOf = currentPlayer,
    mapOf = currentMap,
    transition = self.followingMonTransition,
    inhibitState = self.followingMonState,
  })
  if boot.loadedGame ~= nil then
    -- A restored game opens its saved map through FollowMon_ChangeMon:
    -- without a saved partner object the source marks recreation pending
    -- and FollowMon_RecreateForMap creates the partner on the player's
    -- committed tile, hidden until its first trail step.
    self.followingMon:rejoin("load")
  end
  self.gymMechanism = GymMechanism.new({
    state = self.gymMechanismState,
    geometry = self.gymMechanismGeometry,
    playerOf = currentMechanismPlayer,
    actors = self.actors,
    followingMon = self.followingMon,
    audio = assert(
      self.audio or (self.scriptHosts and self.scriptHosts.audio),
      "the gym mechanism needs the source audio host"
    ),
    cameraOf = currentMechanismCamera,
    foregroundScript = currentForegroundScriptId,
    trainerEngagement = { engagedActor = engagedTrainerActor },
    -- The Vermilion placement reads the durable badge set and draws from the
    -- world random stream; both are composed around this mechanism, so the
    -- lookups resolve their live owners on demand like the engagement above.
    hasBadge = hasLiveBadge,
    randomInt = drawWorldRandomInt,
  })
  -- The initial map's own union decides which runtime-loaded source props the
  -- mechanism presents, exactly like the source map init loading them.
  self.gymMechanism:bindMap(self.runtimeMap)
  -- The Rocket hideout's own effects: the trap and alarm animations those
  -- scripts block on, and the powered-prop projection its map init asks for.
  -- The owner reads the live map, player and world store, so a warp never leaves
  -- it with a stale anchor and its map event key writes land in the executing
  -- script's own variable store. The script platform is composed after this
  -- owner, so the world facade resolves it on each call instead of capturing it.
  local function scriptsWorldState()
    assert(self.scripts ~= nil, "the Rocket hideout effects need the script platform")
    return assert(self.scripts.worldState, "the Rocket hideout effects need the world store")
  end
  -- The hideout owner calls its world facade with method syntax, so these
  -- take the facade as their own discarded receiver.
  local function isWorldFlagSet(_, id)
    return scriptsWorldState():isFlagSet(id)
  end
  local function setWorldVariable(_, id, value)
    return scriptsWorldState():setVar(id, value)
  end
  local rocketWorld = {
    isFlagSet = isWorldFlagSet,
    setVar = setWorldVariable,
  }
  local function currentRuntimeMap()
    return self.session ~= nil and self.session.currentMap or self.runtimeMap
  end
  self.rocketHideoutEffects = RocketHideoutEffects.new({
    playerOf = currentMechanismPlayer,
    runtimeMapOf = currentRuntimeMap,
    -- The effect owner plays every trap and alarm sound itself, so it needs the
    -- source audio host the field composes or its recording script adapter.
    audio = assert(
      self.audio or (self.scriptHosts and self.scriptHosts.audio),
      "the Rocket hideout effects need the source audio host"
    ),
    world = rocketWorld,
    mapEventKeyVariableBase = assert(
      FieldScriptSymbols.variablesByName.VAR_UNK_4036,
      "the map event key variable identity is required"
    ),
    electrodeFlagBase = assert(
      FieldScriptSymbols.flagsByName.FLAG_UNK_96B,
      "the powered prop flag identity is required"
    ),
    foregroundScript = currentForegroundScriptId,
  })
  -- The Olivine lighthouse light-up: the blocking cinematic its script runs
  -- before Jasmine takes her place in her gym. On the final switch tick it
  -- switches the current visit's area lighting to the generated second
  -- dungeon profile (both the render environment the field draws through
  -- and the scene runtime's lighting), exactly like the source's
  -- AreaLightManager_Free/New pair; a map without that profile keeps its
  -- lighting and the cinematic never faults for it.
  local function switchLighthouseAreaLight()
    local runtimeMap = self.runtimeMap or (self.session and self.session.currentMap)
    if runtimeMap == nil then
      return
    end
    FieldMapLoader.switchToSecondDungeonLighting(runtimeMap.renderEnvironment)
    if runtimeMap.sceneRuntime ~= nil then
      FieldMapLoader.switchToSecondDungeonLighting(runtimeMap.sceneRuntime)
    end
  end
  self.lighthouseLightUp = LighthouseLightUp.new({
    audio = assert(
      self.audio or (self.scriptHosts and self.scriptHosts.audio),
      "the lighthouse light-up needs the source audio host"
    ),
    foregroundScript = currentForegroundScriptId,
    switchAreaLight = switchLighthouseAreaLight,
  })
  self.rocketHideoutEffects:bindMap()
  -- The source legendary-story scenes: the wing effect with its own looping
  -- clips and map child, Lance's departure, the Sinjoh Unown circle and egg
  -- cutscenes, and the Arceus montage. One owner per live field; a scene only
  -- presents the generated definitions the field-effect bundle published, and
  -- a missing one faults before the scene claims anything.
  local LegendEventScene = require("libs.hgss.src.field.LegendEventScene")
  local function currentScriptBankId()
    local runtimeMap = self.session ~= nil and self.session.currentMap or self.runtimeMap
    local fieldData = runtimeMap ~= nil and runtimeMap.fieldData or nil
    local bankId = type(fieldData) == "table" and fieldData.scriptBankId or nil
    return type(bankId) == "number" and bankId or nil
  end
  local effectDefinitions = assert(
    self.fieldEffectAssets and self.fieldEffectAssets.effects,
    "the legendary-story scenes require the generated field-effect bundle"
  )
  -- The source machine effect anchors on a map prop's own translation
  -- (FieldSystem_FindMapProp over the build model). The active map's compiled
  -- placements carry that identity, so the scene reads the anchor from here.
  local function propAnchor(memberId)
    local runtimeMap = self.session ~= nil and self.session.currentMap or self.runtimeMap
    local mapProps = runtimeMap ~= nil and runtimeMap.mapProps or nil
    if mapProps == nil then
      return nil
    end
    for _, placement in ipairs(mapProps.placements) do
      if FieldScriptPropAnimations.sourceMemberId(placement.modelKey) == memberId then
        local transform = assert(placement.transform, "a compiled placement carries its transform")
        return { x = transform[13], y = transform[14], z = transform[15] }
      end
    end
    return nil
  end
  self.legendEventScene = LegendEventScene.new({
    definitions = effectDefinitions,
    audio = assert(
      self.audio or (self.scriptHosts and self.scriptHosts.audio),
      "the legend scenes need the source audio host"
    ),
    screen = self.screenFade,
    actors = self.actors,
    playerOf = currentMechanismPlayer,
    foregroundScript = currentForegroundScriptId,
    currentScriptBankId = currentScriptBankId,
    anchorOf = propAnchor,
    cameraOf = currentMechanismCamera,
  })
  self.starterBalls = composeStarterBalls(self)
  self.partySelection = buildPartySelectionHost(self, boot.cacheFs)
  -- The one Day Care owner: the saved custody state restored through the mon
  -- service's own canonical validator, then the feature service over the live
  -- mon, Bag, statistics, and actor owners. The stored bucket resolves from the
  -- loaded record or the finalized new-game candidate, so a fresh game starts
  -- from its own constructor instead of a runtime fallback.
  local DaycareState = require("libs.hgss.src.save.DaycareState")
  local DaycareService = require("libs.hgss.src.field.DaycareService")
  local daycareBucket = boot.loadedGame and boot.loadedGame.daycare
    or assert(boot.activeGame.daycare, "finalized game Day Care bucket is required")
  self.daycareState = DaycareState.restore(daycareBucket, function(mon)
    return self.monService:validateStoredMon(mon)
  end)
  local function currentDaycareMap()
    return self.session ~= nil and self.session.currentMap or self.runtimeMap
  end
  local function drawBreedingLc()
    return self.monService:drawLcRandom()
  end
  -- Breeding continues the mon generation stream for its linear draws and
  -- the companion draw pair for its source 32-bit personality draws, so no
  -- second generator exists anywhere in the field.
  local function drawBreedingMt()
    return assert(self.pokegearRandom, "the Day Care needs the companion draw pair"):mt("daycare_egg_personality")
  end
  -- The hatch matcher reads the current language and game the same way the
  -- source compares them against the saved mon, and the hatched original gift
  -- raises Elm's call plus its story flag.
  local function daycareHasPenalty()
    local clock = self.weatherClock
    if clock == nil or type(clock.hasPenalty) ~= "function" then
      return false
    end
    return clock:hasPenalty() == true
  end
  -- The source SetCallTrigger ringSoon hurry: a Day-Care trigger set
  -- stages its durable flag above, and the transient line hurries here.
  local function acceleratePhoneTrigger(triggerKey)
    local calls = self.incomingCalls
    if calls ~= nil then
      calls:setTrigger(triggerKey, true)
    end
  end
  self.daycare = DaycareService.new({
    state = self.daycareState,
    hasPenalty = daycareHasPenalty,
    mons = self.monService,
    bag = self.bagService,
    stats = self.gameStats,
    actors = self.actors,
    catalog = self.monCatalog,
    care = self.careCatalog,
    profile = self.playerData.profile,
    date = monMetDate,
    lc = drawBreedingLc,
    mt = drawBreedingMt,
    identity = { language = self.monLanguage, game = self.versionId },
    phone = {
      state = assert(self.pokegearState, "the Day Care needs the companion state"),
      eggTriggerKey = self:_pokegearTriggerKey(5),
      eggCallerKey = self:_pokegearTriggerContact(5),
      eggHatchedTriggerKey = self:_pokegearTriggerKey(0),
      accelerate = acceleratePhoneTrigger,
    },
    events = {
      state = assert(self.eventState, "the Day Care needs the field event state"),
      togepiFlagId = FieldScriptSymbols.flagsByName.FLAG_SYS_HATCHED_TOGEPI_EGG,
      eggCallTriggeredFlagId = FieldScriptSymbols.flagsByName.FLAG_SYS_TRIGGER_EGG_CALL,
      eggCallSubscribedFlagId = FieldScriptSymbols.flagsByName.FLAG_SYS_SUBSCRIBED_TO_EGG_CALLS,
    },
    currentMap = currentDaycareMap,
  })
  self:_composePartyMenu(boot.cacheFs)
  -- The one NPC exchange and loan owner: the generated trade records, the
  -- created offered record and the loan/letter receipts over the canonical mon
  -- service. The meeting memo of a loan reads the map section of the source map
  -- id operand through the generated world manifest.
  local NpcTradeService = require("libs.hgss.src.field.NpcTradeService")
  local function mapSectionOfMapId(mapId)
    assert(type(mapId) == "number" and mapId % 1 == 0, "a loan map operand names a map identity")
    local world = self.mapLoader and self.mapLoader.world or nil
    assert(type(world) == "table", "the loan memo needs the generated world manifest")
    local index = world.byId[mapId]
    local record = index ~= nil and world.maps[index] or nil
    assert(type(record) == "table", "the loan memo needs a generated record for map " .. tostring(mapId))
    local section = record.mapSectionNativeId
    assert(type(section) == "number" and section % 1 == 0, "a loan map carries its native map section")
    return section
  end
  self.npcTrade = NpcTradeService.new({
    trades = assert(self.careCatalog.trades, "the care catalog carries the NPC trade records"),
    mons = self.monService,
    identity = { language = self.monLanguage, game = self.versionId },
    mapSectionOf = mapSectionOfMapId,
    date = monMetDate,
  })
  -- The one relearn/teaching owner: the source's ordered current-form
  -- eligibility over the canonical party and the single teaching publication.
  local MoveTutorService = require("libs.hgss.src.field.MoveTutorService")
  self.moveTutor = MoveTutorService.new({
    mons = self.monService,
    tutors = assert(self.careCatalog.tutors, "the care catalog carries the source move tutors"),
  })
  local ApricornBoxHost = require("game.hgss.src.apricorn.ApricornBoxHost")
  self.kurtBoxHost = ApricornBoxHost.new({
    makeApricornBox = assert(
      self.partyMenu.makeApricornBox,
      "Kurt selector uses the composed source Apricorn Box factory"
    ),
    service = self.martService,
    bag = self.bagService,
  })
  local PcApplicationHost = require("game.hgss.src.pc.PcApplicationHost")
  local function createStorage(request)
    return self.partyMenu.makeStorageChild(assert(request.mode, "Storage mode required"))
  end
  local function createMailbox()
    return self.partyMenu.makeMailboxChild()
  end
  local function createPhotoAlbum()
    return self.partyMenu.makePhotoAlbumChild()
  end
  -- The source Hall of Fame showcase child: the immutable recorded history
  -- snapshotted at open and its own presentation owner. The generated
  -- presentation bundle is admitted at open when the artifact is ready and
  -- retries through the presented preparation until it is; a cold bundle
  -- leaves the child unready and input-gated until the artifact arrives.
  local function createHallOfFame()
    local HallOfFameScreenState = require("game.hgss.src.ending.HallOfFameScreenState")
    local HallOfFamePresentation = require("game.hgss.src.ending.HallOfFamePresentation")
    local presentation = HallOfFamePresentation.new(nil)
    if self.derivedAssets ~= nil and type(self.derivedAssets.requestEnding) == "function" then
      pcall(self.derivedAssets.requestEnding, "required")
    end
    -- Admission stays with the per-tick showcase preparation path, which owns
    -- the pending/ready/failed contract. An eager admit here would ignore its
    -- terminal outcome and could mark the presentation ready before its
    -- required images are validated.
    return HallOfFameScreenState.new({ app = "hallOfFame" }, {
      hallOfFame = assert(self.hallOfFame, "the PC showcase needs the saved Hall of Fame history"),
      presentation = presentation,
      audio = self.audio or (self.scriptHosts and self.scriptHosts.audio) or nil,
    })
  end
  -- The bound companion child: one live session over this runtime's own
  -- mon service and walker bucket, composed through the shared walker
  -- composition. The step source is read at open time so the injected
  -- process source (or a test double swapped onto the runtime) is the
  -- one the session borrows; without one the child is recovery-only.
  local PokewalkerCacheModule = require("libs.assets.src.PokewalkerCache")
  local PokewalkerSessionModule = require("game.hgss.src.pokewalker.PokewalkerSession")
  local PokewalkerCompositionModule = require("game.hgss.src.pokewalker.PokewalkerComposition")
  local walkerCoursesCache = nil
  local function walkerCourses()
    if walkerCoursesCache == nil then
      local cacheFs = self.cacheFs
      if cacheFs == nil then
        return nil
      end
      local ok, catalog = pcall(PokewalkerCacheModule.loadCatalog, cacheFs)
      if not ok or type(catalog) ~= "table" or type(catalog.courses) ~= "table" then
        return nil
      end
      walkerCoursesCache = catalog.courses
    end
    return walkerCoursesCache
  end
  local function walkerStepSource()
    return self.stepSource
  end
  local function walkerStoryEligible()
    local scripts = self.scripts
    local world = scripts ~= nil and scripts.worldState or nil
    if world == nil then
      return false
    end
    local scene = world:getVar(FieldScriptSymbols.variablesByName.VAR_SCENE_ELMS_LAB)
    return world:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_GOT_POKEDEX) == true
      and type(scene) == "number"
      and scene >= 4
  end
  local function walkerNationalDex()
    local profile = self.playerData ~= nil and self.playerData.profile or nil
    return profile ~= nil and profile.nationalDex == true
  end
  local function walkerSourceAdmits()
    local source = walkerStepSource()
    if source == nil or type(source.snapshot) ~= "function" then
      return false
    end
    local ok, snapshot = pcall(function()
      return source:snapshot()
    end)
    if not ok or type(snapshot) ~= "table" then
      return false
    end
    -- The shared entry predicate (same policy as the standalone
    -- picker): recoverable permission/error states admit the PC entry
    -- so the screen can offer its retry route; departure re-gates.
    local PokewalkerStateModule = require("game.hgss.src.pokewalker.PokewalkerState")
    return PokewalkerStateModule.sourceAdmitsEntry(snapshot)
  end
  local function walkerAvailable()
    local bucket = self.pokewalkerState ~= nil and self.pokewalkerState:capture() or nil
    if bucket ~= nil and bucket.active ~= nil then
      -- Recovery stays reachable even when the derived course catalog
      -- is unavailable: recall settles against an empty course table
      -- rather than stranding the companion away.
      return true
    end
    if not walkerStoryEligible() then
      return false
    end
    if walkerCourses() == nil then
      return false
    end
    local monService = self.monService
    if monService == nil or monService:pcEmptySpace() < 5 or monService:storedMonCount() == 0 then
      return false
    end
    return walkerSourceAdmits()
  end
  self._walkerAvailable = walkerAvailable
  local function measureWalkerDisplay()
    return assert(self.presentationDisplay, "the bound companion child requires measured field display")
  end
  local function createPokewalker()
    local courses = walkerCourses()
    local coursesReady = courses ~= nil
    if courses == nil then
      assert(
        self.pokewalkerState ~= nil and self.pokewalkerState:active() ~= nil,
        "the bound companion child needs the walker course catalog"
      )
      courses = {}
    end
    local source = walkerStepSource()
    if source == nil then
      -- The recovery-only source refuses departure through the same
      -- boundary contract every other source speaks: its boundary is
      -- the synchronous failed case, so recall alone may recover on
      -- the last durable sample.
      local function walkerUnavailableSnapshot()
        return { status = "unavailable", generation = 0 }
      end
      local function walkerUnavailableBoundary()
        return { generation = 0, requestedAt = 0, failed = true, status = "unavailable" }
      end
      local function walkerBoundaryNoop() end
      source = {
        snapshot = walkerUnavailableSnapshot,
        requestCommitBoundary = walkerUnavailableBoundary,
        cancelCommitBoundary = walkerBoundaryNoop,
      }
    end
    local function walkerReceiptDate()
      local now = assert(self.localClock, "the bound companion child borrows the field clock"):nowLocal()
      return { year = now.year, month = now.month, day = now.day }
    end
    local function walkerLiveCommit()
      self._walkerLiveDirty = true
    end
    local session = PokewalkerSessionModule.openLive({
      monService = assert(self.monService, "the bound companion child borrows the live mon service"),
      pokewalkerState = assert(self.pokewalkerState, "the bound companion child borrows the live walker bucket"),
      stepSource = source,
      courses = courses,
      coursesReady = coursesReady,
      saveId = assert(self.saveId, "the bound companion child names its save"),
      versionId = self.versionId,
      storyEligible = walkerStoryEligible,
      nationalDex = walkerNationalDex,
      bagService = assert(self.bagService, "the bound companion child borrows the live Bag"),
      dexKnowledge = assert(self.dexKnowledge, "the bound companion child borrows the live Dex"),
      onLiveCommit = walkerLiveCommit,
      receiptContext = {
        catalog = assert(self.monCatalog, "the bound companion child borrows the live mon catalog"),
        profile = assert(
          self.playerData ~= nil and self.playerData.profile or nil,
          "the bound companion child borrows the player profile"
        ),
        game = self.versionId,
        language = self.monLanguage,
        charmap = assert(self.fontDef, "the bound companion child borrows the field font").charmap,
      },
      dateProvider = walkerReceiptDate,
    })
    return PokewalkerCompositionModule.open({
      versionId = self.versionId,
      cacheFs = self.cacheFs,
      derivedAssets = self.derivedAssets,
      session = session,
      stepSource = source,
      origin = "pc",
      measureDisplay = measureWalkerDisplay,
      devicePreferences = self.devicePreferences,
    })
  end
  self.pcApplicationHost = PcApplicationHost.new({
    createStorage = createStorage,
    createMailbox = createMailbox,
    createPhotoAlbum = createPhotoAlbum,
    createHallOfFame = createHallOfFame,
    createPokewalker = createPokewalker,
  })
  local PcTerminal = require("game.hgss.src.pc.PcTerminal")
  local function resolveTerminalProp(propRef)
    return self:_resolvePcTerminalProp(propRef)
  end
  self.pcTerminal = PcTerminal.new({
    mailbox = self.mailbox,
    photoAlbum = self.photoAlbum,
    hallOfFame = assert(self.hallOfFame, "the PC terminal needs the saved Hall of Fame history"),
    walkerAvailable = walkerAvailable,
    sourcePolicy = self.partyMenu.pcManifest.terminal,
    resolveTerminalProp = resolveTerminalProp,
  })
  self:_composePokemonCenterHeal(boot.audioService)
  -- The one script-owned word editor child host, composed beside the PC
  -- host: the task owns the source lifecycle, this host owns only the
  -- single child, its readiness, and its result lease.
  local EasyChatScriptHost = require("game.hgss.src.easychat.EasyChatScriptHost")
  self.easyChatScriptHost = EasyChatScriptHost.new({ runtime = self })
  -- The one script-owned Safari area customizer host beside it: the
  -- 716 task owns the source lifecycle, this host owns the single
  -- child, its readiness, the zone commit, and the modified flag.
  local SafariAreaCustomizerScriptHost = require("game.hgss.src.safari.SafariAreaCustomizerScriptHost")
  self.safariAreaCustomizerScriptHost = SafariAreaCustomizerScriptHost.new({ runtime = self })
  -- The one script-owned Safari decoration host beside it: the 717
  -- task owns the source lifecycle, this host owns the single child,
  -- its readiness, and the placement transaction.
  local SafariDecorationScriptHost = require("game.hgss.src.safari.SafariDecorationScriptHost")
  self.safariDecorationScriptHost = SafariDecorationScriptHost.new({ runtime = self })
  -- The one script-owned card game child host, composed beside the word
  -- editor host: the task owns the source lifecycle, this host owns only
  -- the single child, its readiness, and its result lease.
  local VoltorbFlipScriptHost = require("game.hgss.src.voltorbflip.VoltorbFlipScriptHost")
  self.voltorbFlipScriptHost = VoltorbFlipScriptHost.new({ runtime = self })
  -- The one script-owned Alph inscription host beside it: the 714 task
  -- owns the source lifecycle, this host owns the single overlay child
  -- over the live field (no world leave or restore).
  local AlphInscriptionHost = require("game.hgss.src.alph.AlphInscriptionHost")
  self.alphInscriptionHost = AlphInscriptionHost.new({ runtime = self })
  -- The one script-owned photographer capture host beside it: the 615
  -- task owns the source wait, this host owns the single transaction,
  -- its private scene and visual lease, and the exposure choreography.
  local PhotoCaptureHost = require("game.hgss.src.pc.PhotoCaptureHost")
  self.photoCaptureHost = PhotoCaptureHost.new({ runtime = self })
  -- The one script-owned Alph picture-puzzle host beside it: the 713
  -- task owns the world lifecycle, this host owns the single child
  -- and the solved-flag publication after close and restore.
  local AlphPuzzleScriptHost = require("game.hgss.src.alph.AlphPuzzleScriptHost")
  self.alphPuzzleHost = AlphPuzzleScriptHost.new({ runtime = self })
  -- The one script-owned Unown Report host beside it: the
  -- registered task owns the world lifecycle, this host owns the
  -- single book child and its modality publication after close
  -- and restore. The Bag route borrows the same factory directly.
  local UnownReportScriptHost = require("game.hgss.src.alph.UnownReportScriptHost")
  self.unownReportHost = UnownReportScriptHost.new({ runtime = self })
  -- The one script-owned care child host: the hatch task owns the source
  -- lifecycle, this host owns the child, its presentation lease and its
  -- terminal result.
  local PokemonCareScriptHost = require("game.hgss.src.field.PokemonCareScriptHost")
  self.pokemonCareHost = PokemonCareScriptHost.new({ runtime = self })
  -- The one trainer engagement owner: source sight, the two engagement slots,
  -- their approaches, and the trainer-script queries. Composed before the
  -- script platform so the standard trainer scene resolves it as its service.
  local TrainerEncounterCoordinator = require("game.hgss.src.field.TrainerEncounterCoordinator")
  local function currentPlayerFacing()
    return self.player
  end
  local function currentTrainerMap()
    return self.session ~= nil and self.session.currentMap or self.runtimeMap
  end
  local function sessionTick()
    return self.session ~= nil and self.session.tick or 0
  end
  local function currentTrainerCatalog()
    return self._trainerCatalog
  end
  local function trainerWorldState()
    local scripts = self.scripts
    assert(scripts ~= nil, "trainer engagement needs the script platform")
    return scripts.worldState
  end
  local function startTrainerScene(scriptId)
    if self.scripts == nil then
      return false
    end
    return self.scripts.client:startSceneScript(scriptId, sessionTick()) ~= nil
  end
  local function trainerScriptActive()
    return self.scripts ~= nil and self.scripts.scheduler:foregroundEnvironmentId() ~= nil
  end
  local function trainerBattleActive()
    return self.battleCoordinator ~= nil
      and (self.battleCoordinator:activeBattle() ~= nil or self.battleCoordinator:hasLaunch())
  end
  local function trainerDoublesEligible()
    return self.monService:countAliveMons() >= 2
  end
  -- The source checks trainer sight from the field's own ordinary-input
  -- arbitration before new player movement, and again on the committed
  -- arrival tile before step effects and the wild-encounter roll
  -- (TryGetSeenByNpcTrainers in FieldInput_Process). The session owns that
  -- arbitration, so sight hangs off its one admission seam instead of a
  -- parallel list.
  local function trainerFieldReady()
    local session = self.session
    if session == nil then
      return false
    end
    if type(session.admitsTrainerSight) == "function" then
      return session:admitsTrainerSight()
    end
    return false
  end
  local function currentTrainerRegion()
    local map = currentTrainerMap()
    local region = map ~= nil and map.fieldData ~= nil and map.fieldData.region or nil
    assert(type(region) == "string", "the live map carries its native region")
    return region == "KANTO" and "kanto" or "johto"
  end
  local function currentTerrainEffects()
    return self.fieldTerrainEffectController
  end
  local function trainerForegroundId()
    if self.scripts == nil or self.scripts.scheduler == nil then
      return nil
    end
    return self.scripts.scheduler:foregroundEnvironmentId()
  end
  self.trainerEncounter = TrainerEncounterCoordinator.new({
    actors = self.actors,
    catalog = currentTrainerCatalog,
    playerOf = currentPlayerFacing,
    currentMap = currentTrainerMap,
    world = trainerWorldState,
    startScene = startTrainerScene,
    scriptActive = trainerScriptActive,
    battleActive = trainerBattleActive,
    doublesEligible = trainerDoublesEligible,
    fieldReady = trainerFieldReady,
    region = currentTrainerRegion,
    effects = currentTerrainEffects,
    foregroundEnvironmentId = trainerForegroundId,
  })
  -- The League ending's transaction owner composes before the script platform:
  -- the platform forwards it as the injected service behind 163.
  self:_composeGameClear()
  local function frozenNow()
    return self:fieldCivilTime()
  end
  local scriptComposition = require("game.hgss.src.field.FieldScriptComposition").compose(self, {
    cacheFs = boot.cacheFs,
    layoutMessage = boot.layoutMessage,
    fontDef = boot.fontDef,
    audioService = boot.audioService,
    loadedGame = boot.loadedGame,
    mons = self.monService,
    items = self.bagService,
    itemCatalog = self.itemCatalog,
    starterProvider = self.starterProvider,
    starterChoice = self.starterChoice,
    partySelection = self.partySelection,
    mart = self.martHost,
    bank = self.bankHost,
    athletePoints = self.martService,
    travel = self.fieldTravel,
    fieldMoves = self.partyMenu.fieldMoves,
    monNaming = self.monNaming,
    pokemonCare = self.pokemonCareHost,
    npcTrade = self.npcTrade,
    moveTutor = self.moveTutor,
    followingMon = self.followingMon,
    followerInteractionCatalog = self.followerInteractionCatalog,
    followerReactionTicks = self.followerReactionTicks,
    -- Scripts and the follower interaction read the frozen field clock
    -- (Field_GetTimeOfDay/Hour in the source), never the live host clock
    -- this runtime keeps for lighting, encounters, and the calendar pump.
    clock = { nowLocal = frozenNow },
    followerTransition = self.followingMonTransition,
    starterBalls = self.starterBalls,
    battle = self._battleHost,
    pcApplications = self.pcApplicationHost,
    kurtBoxHost = self.kurtBoxHost,
    pcTerminal = self.pcTerminal,
  })
  self.scripts = scriptComposition.scripts
  scriptComposition.restore()
end

-- The League ending: one transaction owner over the canonical owners it stages
-- (the world flags, party, statistics, first-clear stamp, recorded history and
-- travel state) and the one route the host granted the field.
function FieldRuntime:_composeGameClear()
  local GameClearCoordinator = require("game.hgss.src.ending.GameClearCoordinator")
  local HallOfFamePresentation = require("game.hgss.src.ending.HallOfFamePresentation")
  self.endingPresentation = HallOfFamePresentation.new(nil)
  local function scriptsWorldState()
    return assert(self.scripts ~= nil and self.scripts.worldState, "the League ending needs the world store")
  end
  local function locate(mapSymbol, localX, localZ, facing)
    local runtimeMap = assert(self.mapLoader, "the League ending needs the field map loader"):load(mapSymbol)
    local position = assert(self.mapLoader):globalPosition(mapSymbol, localX, localZ)
    local mapX, mapZ = FieldCoordinates.fieldToLocal(runtimeMap, position.x, position.z)
    local surface = closestSurface(runtimeMap, mapX, mapZ, 0)
    -- The destination checkpoint resolves its own effective weather through
    -- the existing field/location/weather owner, never the origin map's
    -- weather and never a hardcoded bedroom literal. Resolution is
    -- mandatory: a destination without effective weather refuses staging
    -- instead of committing a durable checkpoint with stale map weather.
    local renderEnvironment =
      assert(runtimeMap.renderEnvironment, "the ending destination carries its render environment")
    local baseWeatherId = assert(renderEnvironment.baseWeatherId, "the ending destination carries its base weather")
    local weatherId =
      FieldWeatherResolver.resolve(assert(self.weatherCatalog, "the ending needs its weather catalog"), {
        mapId = runtimeMap.mapId,
        baseWeatherId = baseWeatherId,
        eventState = assert(self.eventState, "the ending needs its event state"),
        date = self.weatherClock:today(),
        hasPenalty = self.weatherClock:hasPenalty(),
      })
    assert(type(weatherId) == "number", "the ending destination resolves its effective weather")
    return {
      mapSymbol = mapSymbol,
      mapId = runtimeMap.mapId,
      localX = localX,
      localZ = localZ,
      fieldX = position.x,
      fieldZ = position.z,
      worldY = surface.worldY,
      surfaceId = surface.surfaceId,
      terrainDependencyHash = runtimeMap.terrainDependencyHash,
      facing = facing,
      weatherId = weatherId,
    }
  end
  local function nowLocal()
    local now = assert(self.localClock, "the League ending needs the host clock"):nowLocal()
    return { year = now.year, month = now.month, day = now.day }
  end
  local function detachedMonService(bucket)
    local function metSection()
      local currentMap = self.session and self.session.currentMap or self.runtimeMap
      return assert(currentMap and currentMap.mapSectionNativeId, "a detached party needs the active map section")
    end
    return self:_newMonService(
      bucket,
      assert(self.playerDataContext, "the party needs its charmap").charmap,
      metSection,
      nowLocal
    )
  end
  local function captureEndingCandidate()
    return assert(self.saveCoordinator, "the ending needs the save coordinator"):captureEndingCandidate()
  end
  local function publishEndingRecord(record)
    return self:_publishEndingRecord(record)
  end
  local function setSaveStatus(text)
    self.saveStatus = text
  end
  local function isEndingFlagSet(_, id)
    return scriptsWorldState():isFlagSet(id)
  end
  local function requestEndingAssets(urgency)
    if self.derivedAssets == nil or type(self.derivedAssets.requestEnding) ~= "function" then
      return nil
    end
    return self.derivedAssets.requestEnding(urgency)
  end
  local function loadEndingPresentation()
    return self:_loadEndingPresentation()
  end
  self.gameClear = GameClearCoordinator.new({
    capture = captureEndingCandidate,
    publish = publishEndingRecord,
    setSaveStatus = setSaveStatus,
    worldState = {
      isFlagSet = isEndingFlagSet,
    },
    monService = self.monService,
    detachedMonService = detachedMonService,
    date = nowLocal,
    locate = locate,
    -- The ending's own presentation admits the generated bundle on demand
    -- and retries until it is ready; congratulations and the roll hold
    -- their phases meanwhile instead of playing with no surfaces.
    -- Headless compositions (no display owner) advance on bundle readiness
    -- alone: the coordinator still validates the bundle, but the state
    -- never waits for a GPU/icon receipt without a surface.
    headless = not self.presentation,
    presentation = self.endingPresentation,
    requestAssets = requestEndingAssets,
    loadPresentation = loadEndingPresentation,
    audio = self.audio or (self.scriptHosts and self.scriptHosts.audio),
  })
end

-- Admit the generated ending bundle into one presentation owner through the
-- one feature-local preparation path the PC showcase shares: the semantic
-- ending demand's terminal receipt first, then bundle validation plus every
-- published image the presented phase draws. Pending stays pending with no
-- failure; a terminal demand failure, a malformed bundle, or a missing image
-- attributes its failure. Ready is published only after validation and the
-- actually required draw resources are admitted; a failure publishes no
-- partial readiness. The terminal receipt is kept: callers must not retry a
-- known failed demand as if it were a cold cache.
---@param presentation table<string, unknown>|nil the presentation owner to prepare
---@return table<string, unknown>|nil presentation
---@return string? failure terminal preparation failure, nil while pending or ready
function FieldRuntime:_prepareEndingPresentation(presentation)
  if presentation == nil then
    return nil, nil
  end
  local EndingPresentationLoader = require("game.hgss.src.ending.EndingPresentationLoader")
  local requestEnding
  if self.derivedAssets ~= nil and type(self.derivedAssets.requestEnding) == "function" then
    requestEnding = self.derivedAssets.requestEnding
  end
  return EndingPresentationLoader.prepare(presentation, {
    cacheFs = self.cacheFs,
    requestEnding = requestEnding,
    requiredSections = EndingPresentationLoader.ENDING_SECTIONS,
  })
end

-- Admit the generated ending bundle into the ending's own presentation owner.
---@return string? failure terminal preparation failure, nil while pending or ready
function FieldRuntime:_loadEndingPresentation()
  local _, failure = self:_prepareEndingPresentation(self.endingPresentation)
  return failure
end

-- Publish the ending's one candidate: the same record identity the ordinary
-- save path uses, first publication when nothing is catalog-visible yet.
---@param record table<string, unknown>
---@return boolean
function FieldRuntime:_publishEndingRecord(record)
  local Errors = require("libs.errors.src.Errors")
  local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")
  local store = assert(self.saveStore, "the League ending needs its save store")
  if self.savePublished then
    store:save(record)
    return true
  end
  local ok, err = pcall(store.publishFirst, store, record)
  if ok then
    self.savePublished = true
    return true
  end
  if Errors.is(err) and err.code == GameSaveErrors.GAME_SAVE_ALREADY_PUBLISHED then
    store:save(record)
    self.savePublished = true
    return true
  end
  error(err, 0)
end

-- The Apricorn date pass behind FieldSystem_RegrowApricornTrees: the mart
-- service owns the saved day and the harvested mask, and the field clears the
-- daily ball-making flag and republishes the presented trees on the day the
-- owner actually regrows. The daily dispatcher calls it at the source's own
-- position in the day order, and boot calls it once so a fresh bucket carries
-- its current day without regrowing anything.
---@param date { year: integer, month: integer, day: integer }
function FieldRuntime:_processApricornDate(date)
  local result = self.martService:processApricornDate(date)
  if result.advanced then
    self.eventState:clearFlag(FieldScriptSymbols.flagsByName.FLAG_DAILY_KURT_MAKING_BALLS)
    local treePresentation = self.apricornTreePresentation
    if treePresentation ~= nil then
      treePresentation:syncRegrowth()
    end
  end
end

-- Resolve the retail tag's placed model through its generated semantic role.
-- The returned adapter keeps each model's
-- compiled clip duration alongside its live instance handle.
---@param propRef string
---@return table<string, unknown>
function FieldRuntime:_resolvePcTerminalProp(propRef)
  assert(propRef == "pc_terminal", "PC terminal prop reference is closed")
  local pcManifest = assert(self.partyMenu, "PC terminal needs the menu composition").pcManifest
  local terminal = assert(pcManifest.terminal, "PC terminal source policy is compiled")
  local mapProps = assert(self.runtimeMap.mapProps, "the active map owns canonical scene props")
  local selected
  for _, placement in ipairs(mapProps.placements) do
    if placement.semanticRole == "pc_terminal" then
      local descriptor =
        assert(self.cacheFs:loadLua(MapAssetCache.modelPath(placement.modelKey)), "placed model descriptor is compiled")
      selected = { prop = assert(mapProps:prop(placement.placementIndex)), descriptor = descriptor }
      break
    end
  end
  local selectedProp = assert(selected, "source PC terminal model is present on the active map")
  local clips = assert(selectedProp.descriptor.animations, "terminal model carries compiled animations")
  local instance = selectedProp.prop.instance
  local activeHandle = nil
  local activeFrameCount = nil
  local headlessFrame = nil
  local function slotForRole(role)
    for slot = 0, 1 do
      if terminal.slots[slot].role == role then
        return slot
      end
    end
    error("unknown terminal role: " .. tostring(role), 0)
  end
  local function clipForRole(role)
    local slot = slotForRole(role)
    local clip = assert(clips[slot + 1], "terminal role slot has a compiled model clip")
    assert(type(clip.frameCount) == "number" and clip.frameCount > 0, "terminal clip has its source frame count")
    activeFrameCount = clip.frameCount
    return clip
  end
  local function play(_, role, mode)
    assert(mode == "once", "terminal roles play once")
    assert(activeHandle == nil, "terminal model has one active one-shot clip")
    local clip = clipForRole(role)
    if instance ~= nil then
      local liveClip = assert(instance.definition.animations[slotForRole(role) + 1])
      assert(liveClip.name == clip.name, "live terminal clip order matches its compiled descriptor")
      activeHandle = instance:play(liveClip.name, { loopMode = "once" })
    else
      headlessFrame = 0
      activeHandle = clip
    end
  end
  local function isFinished(_, role)
    assert(activeHandle ~= nil and activeFrameCount ~= nil, "terminal role is playing")
    assert(terminal.slots[slotForRole(role)].role == role, "terminal wait names its active source role")
    if instance ~= nil then
      return activeHandle.player:isComplete()
    end
    headlessFrame = math.min(headlessFrame + 1, activeFrameCount)
    return headlessFrame == activeFrameCount
  end
  local function stop(_, role)
    if activeHandle == nil then
      return
    end
    assert(terminal.slots[slotForRole(role)].role == role, "terminal release names its active source role")
    if instance ~= nil then
      instance:stop(activeHandle)
    end
    activeHandle = nil
    activeFrameCount = nil
    headlessFrame = nil
  end
  return { play = play, isFinished = isFinished, stop = stop }
end

-- Composes the one script-owned mart child host over the real inventory and
-- presentation owners. Children borrow the shared field display and complete
-- Bag contracts; the scheduler remains their only fixed-tick driver.
---@param boot table<string, unknown>
function FieldRuntime:_composeMart(boot)
  local MartHost = require("game.hgss.src.mart.MartHost")
  local MartScreenState = require("game.hgss.src.mart.MartScreenState")
  local BagScreenState = require("game.hgss.src.field.BagScreenState")
  local BagCache = require("libs.assets.src.BagCache")
  local BagOverrides = self.presentationOverrides ~= nil and self.presentationOverrides.bag or nil
  local MartOverrides = self.presentationOverrides ~= nil and self.presentationOverrides.mart or nil
  local function measureDisplay()
    return assert(self.presentationDisplay, "mart children require measured field display")
  end
  local function playSequence(sequence)
    local audio = self.audio or boot.audioService
    if audio ~= nil then
      audio:play(sequence)
    end
  end
  -- Mart children resolve their text cadence per open from the live
  -- player options, so a confirmed option lands on the next buy/sell
  -- without recomposing inventory, scripts, or audio.
  local function createBuy(session)
    return MartScreenState.new({
      session = session,
      manifest = MartCache.loadManifest(boot.cacheFs),
      uiManifest = self.uiManifest,
      fontDef = boot.fontDef,
      textPolicy = TextSpeedPolicy.forSpeed(self.playerData.options.textSpeed),
      effect = playSequence,
      measureDisplay = measureDisplay,
      frameIndex = self.playerData.options.textFrame,
      overrides = MartOverrides,
    })
  end
  local function createSell(session)
    return BagScreenState.new({
      effect = playSequence,
      textPolicy = TextSpeedPolicy.forSpeed(self.playerData.options.textSpeed),
      service = self.bagService,
      cursor = self.bagCursor,
      manifest = BagCache.loadManifest(boot.cacheFs),
      uiManifest = self.uiManifest,
      monCatalog = self.monCatalog,
      heroGender = self.playerData.profile.gender == 0 and "male" or "female",
      context = "sell",
      saleSession = session,
      partyEmpty = self.monService:partyCount() == 0,
      measureDisplay = measureDisplay,
      overrides = BagOverrides,
    })
  end
  local function readFlag(flagId)
    return self.eventState:isFlagSet(flagId)
  end
  local function readVariable(varId)
    return self.eventState:getVar(varId)
  end
  local function currentMartDate()
    return self.localClock:nowLocal()
  end
  local function clearMartUi()
    self.input:clearUi()
  end
  local resolver = self.martStockResolver
  if resolver == nil then
    resolver = VanillaMartStock.resolve
  end
  self.martHost = MartHost.new({
    service = self.martService,
    catalog = { mart = self.martCatalog, items = self.itemCatalog },
    profile = self.playerData.profile,
    localDate = currentMartDate,
    stockResolver = resolver,
    getFlag = readFlag,
    getVar = readVariable,
    createBuy = createBuy,
    createSell = createSell,
    clearUi = clearMartUi,
  })
end

-- Publish residency and the live session only after its collaborators are ready.
---@param boot table<string, unknown>
function FieldRuntime:_startFieldSession(boot)
  local FieldZoneController = require("libs.hgss.src.world.FieldZoneController")
  local function mapForId(mapId)
    return assert(self.residency):mapForId(mapId)
  end
  local function rebindScripts(runtimeMap, player)
    local departingMap = self.runtimeMap
    if departingMap ~= runtimeMap then
      self:_retireFlashDarkness(departingMap)
    end
    self.runtimeMap = runtimeMap
    player.currentMap = runtimeMap
    self.scripts:onZoneChange(runtimeMap)
  end
  local function applyWeather(runtimeMap)
    -- The runtime render environment is always available, even on a
    -- scene-less logical halo, so destination weather resolves against
    -- the destination map itself instead of carrying the source weather.
    self.weatherRuntime = { mapId = runtimeMap.mapId }
    self:_applyEffectiveWeather(runtimeMap)
    self:_captureFlashDarknessCameraOffset(runtimeMap, self.player, self.camera)
  end
  local function enterAudio(runtimeMap)
    if self.audio and self.audio.enterZone then
      self.audio:enterZone(runtimeMap)
    end
  end
  local function onZoneChange(change)
    self.lastZoneChange = change
    -- A seamless crossing is the only place the section fact is announced, and
    -- the section fact ignores source/destination map identity. The zone
    -- rebind has already published the destination logical map.
    if change.mapSectionChanged and self.mapNameBanner ~= nil then
      assert(
        self.runtimeMap.mapId == change.newMapId,
        "a seamless zone change must publish its destination map before the callback"
      )
      self.mapNameBanner:request(change.newMapId, self.runtimeMap.mapSectionNativeId)
    end
  end
  self.zoneController = FieldZoneController.new({
    currentMap = self.runtimeMap,
    mapForId = mapForId,
    rebindScripts = rebindScripts,
    applyWeather = applyWeather,
    enterAudio = enterAudio,
    onChange = onZoneChange,
  })

  local FieldResidencyCoordinator = require("libs.hgss.src.world.FieldResidencyCoordinator")
  local function coverageProvider()
    return self.physicalCoverage
  end
  local function resolveInteraction(_, snapshot)
    return self.interactionResolver:resolve(snapshot)
  end
  local function enterMapActors()
    local restore = boot.initialActorRestore
    if restore ~= nil then
      assert(self.runtimeMap.mapId == boot.initialActorRestoreMapId, "loaded actor snapshot map mismatch")
    end
    -- The destination map entry creates its actors under the cover: flag
    -- changes queued by the blocked warp script or the transition lifecycle
    -- become visible here, never during the old view's fade-out.
    self.actors:syncEventStateChanges(true)
    self.actors:enterMap(self.runtimeMap, self.eventState, restore)
    if restore ~= nil then
      boot.initialActorRestore = nil
      boot.initialActorRestoreMapId = nil
    end
  end
  local onPreparedMap
  if self.audio then
    local function prewarmMapMusic(runtimeMap)
      self.audio:prewarmMapMusic(runtimeMap)
    end
    onPreparedMap = prewarmMapMusic
  end
  self.residency = FieldResidencyCoordinator.new({
    coverage = self.physicalCoverage,
    mapLoader = self.mapLoader,
    actors = self.actors,
    zoneController = self.zoneController,
    composeMap = boot.composeCurrentMap,
    onPreparedMap = onPreparedMap,
  })
  self.residency:initialize()
  -- The boot position drives halo ordering from the first frame: a player who
  -- starts near a boundary must not walk corner-to-corner before the imminent
  -- frontier is predicted.
  if self.player ~= nil then
    self.residency:setPrefetchFocus(self.player.fieldX, self.player.fieldZ, self.player.facing)
  end

  local function sessionContextChoicePresentation()
    return self:contextChoicePresentation()
  end
  local function partyKnowsMove(move)
    return self.monService:partySlotWithMove(move) ~= nil
  end
  local function useRegisteredItem(slot)
    local itemKey = self.bagService:registeredItems()[slot]
    return itemKey ~= nil and self:useKeyItem(itemKey, true)
  end
  local function publishRoamerConnection(sourceMapId, destinationMapId)
    self:publishRoamerTransition("connection", sourceMapId, destinationMapId)
  end
  local function safariInteractionFacts()
    local host = self.safariScriptHost
    if host == nil then
      return nil
    end
    return host:interactionEligibility()
  end
  self.session = FieldSession.new({
    versionId = self.versionId,
    currentMap = self.runtimeMap,
    player = self.player,
    camera = self.camera,
    transition = self.transition,
    actors = self.actors,
    playerVisual = self.playerVisual,
    dialogue = self.dialogue,
    input = self.input,
    scriptScheduler = self.scripts.scheduler,
    scriptClient = self.scripts.client,
    initController = self.scripts.initController,
    menuHost = self.menuHost,
    yesNoHost = self.yesNoHost,
    contextChoice = self.contextChoiceProvider,
    contextChoicePresentation = sessionContextChoicePresentation,
    starterChoice = self.starterChoice,
    partySelection = self.partySelection,
    martHost = self.martHost,
    bankHost = self.bankHost,
    kurtBoxHost = self.kurtBoxHost,
    registeredItemUse = useRegisteredItem,
    fieldMoves = self.partyMenu.fieldMoves,
    overworld = self.overworld,
    monNaming = self.monNaming,
    signpost = self.signpost,
    applicationHost = self.applicationHost,
    pcApplications = self.pcApplicationHost,
    -- The session's fixed-tick audio collaborator is the production
    -- GameSound only; a recording script adapter is a script service, not
    -- a session collaborator.
    audio = self.audio,
    navigationBoundary = require("libs.hgss.src.world.FieldNavigationBoundary").new({
      zoneController = self.zoneController,
      residencyCoordinator = self.residency,
      coverageProvider = coverageProvider,
    }),
    interactions = {
      resolve = resolveInteraction,
    },
    eventResolver = FieldEventResolver,
    eventState = self.eventState,
    fieldEntranceIndicator = self.fieldEntranceIndicator,
    incomingCalls = assert(self.incomingCalls, "the field session routes the ambient phone opportunity"),
    pokegearApplications = self.pokegear and self.pokegear.scriptHost or nil,
    easyChatScriptHost = self.easyChatScriptHost,
    safariAreaCustomizerScriptHost = self.safariAreaCustomizerScriptHost,
    safariDecorationScriptHost = self.safariDecorationScriptHost,
    alphInscriptionHost = self.alphInscriptionHost,
    photoCaptureHost = self.photoCaptureHost,
    alphPuzzleHost = self.alphPuzzleHost,
    unownReportHost = self.unownReportHost,
    safariInteractionFacts = safariInteractionFacts,
    voltorbFlipScriptHost = self.voltorbFlipScriptHost,
    pokemonCare = self.pokemonCareHost,
    enterMapActors = enterMapActors,
    autoAcknowledgePresentation = not self.presentation,
    terrainEffects = self.fieldTerrainEffectController,
    playerAvatar = self.playerAvatar,
    progression = PlayerProgression.new(self.playerData.profile),
    partyKnowsMove = partyKnowsMove,
    gymMechanism = self.gymMechanism,
    roamerTransitions = {
      connection = publishRoamerConnection,
    },
  })
  -- New-sight admission rides the session's single ordinary-input arbiter,
  -- immediately after a refused on-frame script (FieldInput_Process order).
  -- Approach advancement stays here in the outer fixed loop; only admission
  -- moves into the session so a simultaneously eligible script keeps the tick.
  if self.trainerEncounter ~= nil and type(self.session.setTrainerSightClaim) == "function" then
    local coordinator = assert(self.trainerEncounter, "the trainer coordinator owns sight admission")
    self.session:setTrainerSightClaim(function()
      return coordinator:tryEngage()
    end)
  end
  if boot.loadedGame and boot.loadedGame.weatherId ~= nil then
    self:_setLiveWeather(self.runtimeMap, boot.loadedGame.weatherId)
  else
    self:_applyEffectiveWeather(self.runtimeMap)
  end
  -- A restored game opens the field on its saved map: the source loads that map
  -- with INIT_SCRIPT_ON_LOAD and INIT_SCRIPT_ON_RESUME and reaches
  -- INIT_SCRIPT_ON_TRANSITION only through a warp, so a Continue never re-runs
  -- the map's transition scripts.
  self.session:beginMapEntry(boot.loadedGame ~= nil and "load" or "full")
  self:_captureFlashDarknessCameraOffset(self.runtimeMap, self.player, self.camera)
  self.playTime = boot.loadedGame and PlayTime.new(boot.loadedGame.playTimeSeconds) or self.game.playTime
  assert(self.playTime and self.playTime.start and self.playTime.advance, "game play time is required")
  self.playTime:start()
  -- A locked MENU button never flashes on its first frame: park the shared
  -- slide fully out until the Mom unlock frees it, so the unlock slides in.
  if self.shortcutSlide ~= nil and not self:closedHudMenuUnlocked() then
    while not self.shortcutSlide:isHidden() do
      self.shortcutSlide:updateFixed(true)
    end
  end

  self.weatherRuntime = { mapId = self.runtimeMap.mapId }
end

function FieldRuntime.new(game, options)
  assert(type(game) == "table", "field runtime requires a finalized or loaded game")
  assert(type(game.versionId) == "string" and game.versionId ~= "", "field runtime game version is required")
  options = options or {}
  assert(
    options.martStockResolver == nil or type(options.martStockResolver) == "function",
    "martStockResolver must be a function"
  )
  local effectiveOverrideFs = options.overrideFs
    or RepoFs.new(love.filesystem.getSourceBaseDirectory(), love.filesystem)
  local self = setmetatable({
    game = game,
    versionId = game.versionId,
    saveId = game.saveId,
    viewportWidth = options.viewportWidth or WindowConfig.REFERENCE_WIDTH,
    viewportHeight = options.viewportHeight or WindowConfig.REFERENCE_HEIGHT,
    screenTopology = options.screenTopology,
    overrideFs = effectiveOverrideFs,
    presentation = options.presentation == true,
    scriptHosts = options.scriptHosts,
    dayNight = options.dayNight,
    audioOutput = options.audioOutput,
    devicePreferences = options.devicePreferences,
    inputProfile = options.inputProfile,
    derivedAssets = options.derivedAssets,
    cacheFs = options.cacheFs,
    saveStore = options.saveStore,
    savePublished = false,
    returnToMainMenu = options.returnToMainMenu,
    stepSource = options.stepSource,
    endingPresentation = nil,
    localClock = options.localClock or LocalClock.system(),
    weatherClock = options.weatherClock,
    presentationOverrides = options.presentationOverrides,
    martStockResolver = options.martStockResolver,
    fieldPixelScale = FieldPixelScale.new(options.fieldScaleConfig or FieldPresentation.fieldScale),
    overworld = FieldOverworldLifecycle.new(),
    propAnimations = FieldScriptPropAnimations.new(),
    assetNeeds = AssetNeedsRegistry.new(),
  }, FieldRuntime)
  -- The actual-display measurement owner: shared when the product root
  -- supplies one, otherwise a runtime-owned context whose provider tracks
  -- the latest resize topology (or the context default without one). The
  -- runtime never acquires graphics itself.
  self._displayTopology = options.screenTopology
  if options.displayContext ~= nil then
    self.displayContext = options.displayContext
  else
    local function displayTopologyProvider()
      return self._displayTopology
    end
    local provider
    if options.screenTopology ~= nil then
      provider = displayTopologyProvider
    end
    self.displayContext = DisplayContext.new({ graphics = options.displayGraphics, topologyProvider = provider })
  end
  self.saveCoordinator = FieldSaveCoordinator.new(self)
  self.worldSwapCoordinator = FieldWorldSwapCoordinator.new(self)
  self.menuComposer = FieldMenuCompositionCoordinator.new(self)
  local function frozenFieldNow()
    return self:fieldCivilTime()
  end
  self.weatherClock = self.weatherClock or defaultWeatherClock(frozenFieldNow)
  self:_load(options)
  return self
end

function FieldRuntime:_load(loadOptions)
  local boot = {}
  -- Attributable boot-phase timings for the field-entry performance
  -- contract (R07): each synchronous boot phase records its own wall time
  -- so a residual-hotspot table can name the actual dominator instead of
  -- guessing. Timings are diagnostics only and never gate construction.
  local clock = (love ~= nil and love.timer ~= nil and love.timer.getTime) or os.clock
  local timings = {}
  self.bootPhaseTimings = timings
  local function measure(name, fn)
    local started = clock()
    local ok, err = pcall(fn)
    timings[name] = (clock() - started) * 1000.0
    if not ok then
      error(err, 0)
    end
  end
  local ok, err = pcall(function()
    measure("loadRuntimeAssets", function()
      self:_loadRuntimeAssets(boot, loadOptions)
    end)
    measure("loadInitialWorld", function()
      self:_loadInitialWorld(boot)
    end)
    measure("composeTransitions", function()
      self:_composeTransitions(boot)
    end)
    measure("composeFieldUi", function()
      self:_composeFieldUi(boot)
    end)
    measure("composeFieldServices", function()
      self:_composeFieldServices(boot)
    end)
    measure("startFieldSession", function()
      self:_startFieldSession(boot)
    end)
  end)
  -- Construction is binary: a failed boot releases everything acquired so
  -- far exactly once, then the original failure propagates to the caller.
  -- There is no half-constructed runtime; boot failures always propagate.
  if not ok then
    local teardownFailure = self:_releaseAll()
    if teardownFailure ~= nil then
      error(tostring(err) .. "; card game teardown: " .. tostring(teardownFailure), 0)
    end
    error(err, 0)
  end
end

-- Seconds between deferred party-warmup retries while selector manifests
-- are still staging.
local PARTY_PREFETCH_RETRY_SECONDS = 1.0

-- Indivisible background cell-preparation steps the field staging pass may spend
-- in one frame. Two steps keep the halo ahead of the player without letting a
-- long-lost prefetch backlog own the frame; each step is itself bounded (one
-- descriptor read, one collision decode, one presentation realization).
local FIELD_STAGE_UNITS_PER_FRAME = 2

-- Warms the live party's compiled assets once per party revision, plus a
-- bounded retry while selector manifests are still staging. Best effort
-- only: a deferral rearms the cooldown instead of failing the update,
-- and the required display demands stay the correctness path.
function FieldRuntime:_pollPartyAssetWarmup(dt)
  local service = assert(self.monService, "party warmup requires the live mon service")
  local revision = service:partyRevision()
  local cooldown = self._partyPrefetchCooldown or 0
  if revision == self._partyPrefetchRevision then
    if cooldown <= 0 then
      return
    end
    cooldown = cooldown - dt
    self._partyPrefetchCooldown = cooldown
    if cooldown > 0 then
      return
    end
  end
  local warmed = PartyAssetPrefetch.prefetch({
    monService = service,
    cacheFs = assert(self.cacheFs, "party warmup requires the version cache filesystem"),
    derivedAssets = assert(self.derivedAssets, "party warmup requires the semantic derived-asset host"),
    manifests = self._partyPrefetchManifests,
  })
  self._partyPrefetchRevision = revision
  if warmed then
    self._partyPrefetchCooldown = 0
  else
    self._partyPrefetchCooldown = PARTY_PREFETCH_RETRY_SECONDS
  end
end

-- Re-runs the live party near warmup on the next update: battle admission
-- refreshes the bench portrait, cry, and effect demands even when the
-- party revision has not changed since map entry. Marker-only; the next
-- update still skips without its mon service, cache, or asset host.
function FieldRuntime:refreshPartyWarmup()
  self._partyPrefetchRevision = nil
  self._partyPrefetchCooldown = 0
end

-- Retail saves at stroll start and again at return/receive
-- (StartStroll_Save and LinkSave_Save): a live companion transfer
-- is durable the moment it publishes, not at the player's next
-- manual Save. The live session marks the field dirty on each
-- owner publication; this hook writes the record once the child
-- has closed and ordinary capture is stable again, retrying per
-- tick while capture refuses (the PC child itself blocks capture).
function FieldRuntime:_publishWalkerLiveIfStable()
  if self._walkerLiveDirty ~= true or self.saveCoordinator == nil or self.saveStore == nil then
    return
  end
  -- Publish only from a settled idle field (the manual-Save shape):
  -- capturing mid-PC-task would serialize a script state a reboot
  -- cannot resume. The dirty flag retries every tick until then.
  local session = self.session
  if
    session == nil
    or type(session.isRoamingFree) ~= "function"
    or not session:isRoamingFree()
    or type(session.player) ~= "table"
    or session.player.motion ~= "idle"
    or (type(session.player.isForcedMoving) == "function" and session.player:isForcedMoving())
    or (session.transition ~= nil and session.transition.phase ~= "idle")
  then
    return
  end
  local record = self.saveCoordinator:capture(false)
  if record == nil then
    return
  end
  local ok = pcall(function()
    if self.savePublished then
      self.saveStore:save(record)
    else
      self.saveStore:publishFirst(record)
      self.savePublished = true
    end
  end)
  if ok then
    self._walkerLiveDirty = false
  end
end

-- Keeps the field BGM ducked exactly while the companion child is the
-- active PC application overlay.
function FieldRuntime:_syncPokewalkerAudioDuck()
  local audio = self.audio
  if audio == nil or type(audio.setPokewalkerOpen) ~= "function" then
    return
  end
  local host = self.pcApplicationHost
  local open = false
  if host ~= nil and type(host.isActive) == "function" and host:isActive() then
    local status = type(host.status) == "function" and host:status() or nil
    open = type(status) == "table" and status.app == "pokewalker"
  end
  audio:setPokewalkerOpen(open)
end

function FieldRuntime:update(dt)
  self:_publishWalkerLiveIfStable()
  self:_syncPokewalkerAudioDuck()
  local maxSemanticDt = FieldSession.FIXED_DT * FieldSession.MAX_CATCH_UP_TICKS
  local acceptedDt = math.min(dt, maxSemanticDt)
  if self.playTime then
    self.playTime:advance(acceptedDt)
  end

  if self.residency then
    -- Background cell staging owns a small, explicitly bounded share of each
    -- frame: two indivisible preparation steps (a descriptor read, one
    -- presentation realization, ...), never an unbounded catch-up pass. The
    -- halo ahead of the player is what keeps a seamless boundary from waiting.
    -- The predicted window's region and draw-list assembly rides the same call
    -- but bounds itself by measured time, so a whole-window build fills in
    -- across frames instead of owning the one that crosses the boundary.
    self.residency:updatePrefetch(FIELD_STAGE_UNITS_PER_FRAME)
  end

  -- Consumers observe party changes by polling partyRevision, so the
  -- near-urgency asset warmup rides the same poll: save-load boot warms
  -- the loaded party on its first update and every later party mutation
  -- rewarms through its revision bump. Cache and host absence (a
  -- headless seam without derived assets) skips warmup without touching
  -- the required display demands.
  if self.monService ~= nil and self.cacheFs ~= nil and self.derivedAssets ~= nil then
    self:_pollPartyAssetWarmup(dt)
  end

  self.session.accumulator = self.session.accumulator + acceptedDt
  self.transition:beginHostUpdate()
  -- Reconcile the battle input gate before any fixed tick can initiate
  -- player movement, interactions, or menu actions.
  self:_reconcileBattleGate()
  local FIXED_DT = FieldSession.FIXED_DT
  local MAX_CATCH_UP = FieldSession.MAX_CATCH_UP_TICKS
  local EPSILON = 1e-12
  local fieldExecuted = 0
  while self.session.accumulator + EPSILON >= FIXED_DT and fieldExecuted < MAX_CATCH_UP do
    self.session.accumulator = self.session.accumulator - FIXED_DT
    if self.pokemonCenterHeal then
      self.pokemonCenterHeal:updateFixed()
    end
    -- The mechanism's presented source props advance their own clip clocks on
    -- the same fixed tick, and the one gameplay mechanism the field drives
    -- without a script - the Blackthorn platform action - advances here too;
    -- gameplay state is untouched by the presentation half.
    if self.gymMechanism then
      self.gymMechanism:updatePresentation()
      self.gymMechanism:updateFixed()
    end
    if self.rocketHideoutEffects then
      self.rocketHideoutEffects:updatePresentation()
    end
    if self.lighthouseLightUp then
      self.lighthouseLightUp:updatePresentation()
    end
    if self.legendEventScene then
      self.legendEventScene:updatePresentation()
    end
    -- The transient banner advances one fixed tick before the session so a
    -- request created during this tick keeps its initial source displacement
    -- until the next tick, even while a transition holds input.
    if self.mapNameBanner then
      self.mapNameBanner:updateFixed()
    end
    -- Advancing an already engaged approach rides the outer fixed loop.
    -- New-sight admission rides the session's ordinary-input arbiter after
    -- a refused on-frame script, so the coordinator never preempts a
    -- simultaneously eligible map script. The gate still borrows the
    -- session's exact ordinary-input admission decision.
    if self.trainerEncounter then
      self.trainerEncounter:updateFixed()
    end
    -- The shortcut cluster slides out while the start menu is open,
    -- whenever a cutscene, dialogue, or other modal holds the field, and
    -- while a warp transition runs. Overworld streaming (map connections)
    -- never takes the transition, so the cluster stays put there.
    if self.shortcutSlide then
      local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
      local transitionHeld = self.transition ~= nil and self.transition.phase ~= FieldTransition.PHASES.idle
      self.shortcutSlide:updateFixed(
        self.applicationHost:isActive()
          or not self.session:isRoamingFree()
          or transitionHeld
          or not self:closedHudMenuUnlocked()
      )
    end
    local inputSnapshot = self.input:snapshot()
    local entryWasActive = self.session.mapEntryController:isActive()
    self.session:updateFixed(inputSnapshot)
    if entryWasActive and not self.session.mapEntryController:isActive() then
      -- Flag writes performed by the entry's on-load/on-resume lifecycles
      -- reconcile with the destination actors as the entry settles under the
      -- cover, before the blocked warp script resumes its reveal.
      self.actors:syncEventStateChanges(true)
    end
    self:_reconcileSafariVisitFlag()
    self:_reconcileBugContestFlag()
    if self:_stepTitleReturn() then
      return
    end
    self:_stepSaveFeedback()
    self:_advanceFlashDarkness(self.runtimeMap)
    if self.scripts and self.scripts.fieldMoveCue then
      self.scripts.fieldMoveCue:updateFixed()
      if self.fieldMoveEffectStep ~= nil then
        self.fieldMoveEffectStep(self.scripts.fieldMoveCue)
      end
    end
    self.fishingHost:updateFixed()
    -- The League ending owns the field from 163 until it published and rolled
    -- the source credits: it is one blocking application, so it acquires the
    -- field's modal input lane and advances on this same fixed tick from that
    -- lane's canonical edges. A completed ending releases the suspended source
    -- script before it could resume, then hands the host its main-menu route.
    if self.gameClear ~= nil and self.gameClear:isActive() then
      if not self._endingUi then
        self.input:beginUi(self.session.tick + 1)
        self._endingUi = true
      end
      -- The full phase receipt admits in FieldState before this fixed tick
      -- (images, text, icons, party names); the state holds its clock on
      -- the draw receipt so catch-up ticks cannot run ahead of the
      -- surface. Headless compositions without a presentation owner keep
      -- the explicit headless timeline via GameClearState.
      local endingStatus = self.gameClear:updateFixed({
        actionPressed = inputSnapshot.actionPressed == true,
        cancelPressed = inputSnapshot.cancelPressed == true,
        menuPressed = inputSnapshot.menuPressed == true,
        uiEvents = self.input:uiSnapshot(self.session.tick + 1),
      })
      if endingStatus == "complete" then
        if self:_finishLeagueEnding() then
          return
        end
      end
    elseif self._endingUi then
      -- The ending closed without completing (the application exited): its
      -- modal lifetime ends with it.
      self.input:clearUi()
      self._endingUi = false
    end
    if self.hoOhAppearanceScene then
      self.hoOhAppearanceScene:updateFixed()
    end
    fieldExecuted = fieldExecuted + 1
    -- One committed step is considered per fixed tick, before another
    -- catch-up tick can start a step: an accepted encounter claims the
    -- launch (and its input/foreground hold) synchronously, so the next
    -- tick in this same update already sees the held field.
    self:_consumeCommittedStep()
    self:_settleEggHatchClaim()
    -- The follower reconciles once per fixed tick, after player and
    -- transition commits inside the session update and before the next
    -- tick's actor finalization and draw reads. The follower transition
    -- advances once per fixed tick right after, so a same-tick start
    -- observes the committed placement. A presented battle holds both
    -- clocks alongside player movement; otherwise the field can jump
    -- when revealed.
    local sessionHold = self.session.isForegroundHoldActive
    local gameplayHeld = sessionHold ~= nil and sessionHold(self.session) or false
    if self.followingMon and not gameplayHeld then
      local currentMap = assert(self.session.currentMap, "field logical map is required")
      local actors = assert(self.actors, "field actor manager is required")
      local entry = assert(self.session.mapEntryController, "field map-entry controller is required")
      local logicalMapId = assert(currentMap.mapId, "field logical map identity is required")
      local actorMapId = actors.currentMapId
      if actorMapId == logicalMapId then
        local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
        if self.transition.phase ~= FieldTransition.PHASES.preview then
          -- Retail keeps the follower hidden for the whole bike and surf rides.
          local avatarState = self.playerAvatar:durableState()
          self.followingMon:setStowed(avatarState == "cycling" or avatarState == "surfing")
          self.followingMon:update()
          -- The follower commits its own step after the session tick; publish
          -- it in this same tick so its grass lands with its feet.
          self.session:emitCommittedActorSteps()
        end
      elseif entry:isActive() then
        -- Map entry owns publication of the destination actor set. Until it
        -- publishes an identity, the follower has no coherent map to
        -- reconcile against.
      elseif actorMapId == nil then
        assert(false, "field actor map identity is required")
      else
        assert(false, "field actor map ownership drifted outside map entry")
      end
    end
    if self.followingMonTransition and not gameplayHeld then
      self.followingMonTransition:updateFixed()
    end
    -- Reflections observe every object once all of them moved this tick. A
    -- discontinuous swap can publish the new session map before its actor
    -- entry, while the old map's collision grid is already released.
    local reflections = assert(self.fieldReflections, "field reflections are unavailable")
    if self.actors:activeMap() == self.session.currentMap then
      reflections:updateField({
        map = self.session.currentMap,
        player = self.player,
        playerVisual = self.playerVisual,
        playerAvatar = self.playerAvatar,
        actors = self.actors,
      })
    else
      reflections:clear()
    end
    -- The script-owned starter modal advances its retail transition clocks
    -- once per fixed tick while open, after the scheduler poll above has
    -- applied this tick's UI events: the next poll observes settled
    -- rotations, confirmations, and lock exits deterministically.
    if self.starterChoice and self.starterChoice:isActive() then
      self.starterChoice:update()
    end
    local applicationError = self.applicationHost:error()
    if applicationError ~= nil then
      error(applicationError, 0)
    end
    -- The scheduler-owned word editor child reports its preparation
    -- failure through its inspected status: the runtime never prepares
    -- or steps the child here, only cancels the owning foreground and
    -- rethrows the original error.
    local easyChatHost = self.easyChatScriptHost
    if easyChatHost ~= nil and easyChatHost:isActive() then
      local childStatus = easyChatHost:status()
      if type(childStatus) == "table" and childStatus.preparationError ~= nil then
        self:failEasyChatPresentation("word editor preparation failed: " .. tostring(childStatus.preparationError))
      end
    end
    -- The area customizer child reports preparation failure the same
    -- way: cancel the owning foreground and surface the original error.
    local safariCustomizerHost = self.safariAreaCustomizerScriptHost
    if safariCustomizerHost ~= nil and safariCustomizerHost:isActive() then
      local childStatus = safariCustomizerHost:status()
      if type(childStatus) == "table" and childStatus.preparationError ~= nil then
        self:failSafariAreaCustomizerPresentation(
          "safari area customizer preparation failed: " .. tostring(childStatus.preparationError)
        )
      end
    end
    -- The inscription child reports preparation failure the same way.
    local alphInscriptionHost = self.alphInscriptionHost
    if alphInscriptionHost ~= nil and alphInscriptionHost:isActive() then
      local childStatus = alphInscriptionHost:status()
      if type(childStatus) == "table" and childStatus.preparationError ~= nil then
        self:failAlphInscriptionPresentation(
          "alph inscription preparation failed: " .. tostring(childStatus.preparationError)
        )
      end
    end
    -- The photographer capture child advances only its bounded
    -- preparation here; its source phases advance on the task poll.
    local photoCaptureHost = self.photoCaptureHost
    if photoCaptureHost ~= nil and photoCaptureHost:isActive() then
      photoCaptureHost:prepare()
      local childStatus = photoCaptureHost:status()
      if type(childStatus) == "table" and childStatus.preparationError ~= nil then
        self:failPhotoCapturePresentation(
          "photographer capture preparation failed: " .. tostring(childStatus.preparationError)
        )
      end
    end
    -- The picture-puzzle child reports preparation failure the same way.
    local alphPuzzleHost = self.alphPuzzleHost
    if alphPuzzleHost ~= nil and alphPuzzleHost:isActive() then
      local childStatus = alphPuzzleHost:status()
      if type(childStatus) == "table" and childStatus.preparationError ~= nil then
        self:failAlphPuzzlePresentation("alph puzzle preparation failed: " .. tostring(childStatus.preparationError))
      end
    end
    -- The Unown Report child reports preparation failure the same way.
    local unownReportHost = self.unownReportHost
    if unownReportHost ~= nil and unownReportHost:isActive() then
      local childStatus = unownReportHost:status()
      if type(childStatus) == "table" and childStatus.preparationError ~= nil then
        self:failUnownReportPresentation("unown report preparation failed: " .. tostring(childStatus.preparationError))
      end
    end
    -- The decoration child reports preparation failure the same way.
    local safariDecorationHost = self.safariDecorationScriptHost
    if safariDecorationHost ~= nil and safariDecorationHost:isActive() then
      local childStatus = safariDecorationHost:status()
      if type(childStatus) == "table" and childStatus.preparationError ~= nil then
        self:failSafariDecorationPresentation(
          "safari decoration preparation failed: " .. tostring(childStatus.preparationError)
        )
      end
    end
    -- The scheduler-owned card game child reports its preparation failure
    -- through its inspected status the same way: only cancel the owning
    -- foreground and rethrow the original error.
    local voltorbFlipHost = self.voltorbFlipScriptHost
    if voltorbFlipHost ~= nil and voltorbFlipHost:isActive() then
      local childStatus = voltorbFlipHost:status()
      if type(childStatus) == "table" and childStatus.preparationError ~= nil then
        self:failVoltorbFlipPresentation("card game preparation failed: " .. tostring(childStatus.preparationError))
      end
    end
    -- The care child's host records its terminal preparation failure
    -- instead of raising inside the task poll, where the scheduler would
    -- turn it into a quiet script fault.
    local careHost = self.pokemonCareHost
    local careFailure = careHost ~= nil and careHost:presentationFailure() or nil
    if careFailure ~= nil then
      self:_failApplicationPresentation(careFailure, careHost)
    end
    local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
    local preview = self.transition.preview
    local pausePreviewHold = self.transition.phase == FieldTransition.PHASES.preview
      and preview ~= nil
      and preview:status().stage == "hold"
      and not self.session:destinationWorldPresentable()
    if not pausePreviewHold then
      self.transition:updateSourceFrame()
    end
    self.screenFade:updateSourceFrame()
    self.scentTint:updateSourceFrame()
    if self.poisonEffect ~= nil then
      self.poisonEffect:updateSourceFrame()
    end
    if self.blackoutFlow then
      self.blackoutFlow:updateSourceFrame()
    end
    if self.audio then
      self.audio:updateSoundFrame()
    end
  end
  if self.session.accumulator + EPSILON >= FIXED_DT then
    local discarded = math.floor((self.session.accumulator + EPSILON) / FIXED_DT)
    self.session.accumulator = self.session.accumulator - discarded * FIXED_DT
  end

  -- After the fixed ticks: a tick may activate a new map, whose render
  -- environment must carry the current time in the frame that draws it.
  self:_pumpIncomingClock()
  self:_refreshFieldTimeOfDay()

  -- The owned battle lifetime pumps once per runtime update, after the
  -- field settles: simulation and presentation acknowledgements advance
  -- together while entry/return readiness still gates phase transitions.
  -- Step encounters were already considered once per fixed tick above. A
  -- presented launch advances only through its envelope's fixed driver,
  -- never through this host-update pump as well.
  if self.battleCoordinator:shouldPumpFromHost() then
    self.battleCoordinator:updateBattle()
  end
  self.battleCoordinator:prefetchEncounterScene()
  -- Lifetimes may have settled or released during pumping, so reconcile
  -- the gate again before the next update observes it.
  self:_reconcileBattleGate()
  -- Soft prediction round for the current/near working set at end of
  -- update: enrolls background audio demand and trims idle caches at epoch
  -- commit. Steady-state updates only adopt ready payloads; drawing never
  -- prunes.
  self:_refreshPrediction()
  -- Background asset preparation: one bounded slice of the jobs the
  -- prediction round enrolled, once per host update.
  self.assetNeeds:step(ASSET_NEEDS_STEP_SECONDS)
  -- The audio output clock: pump PCM from the engine into the host sink once
  -- per runtime update, separate from the field fixed tick (the sink never
  -- advances game-semantic audio state).
  if self.audioSink then
    self.audioSink:update()
  end
  if self.transition.error then
    local context = self.transition.warpContext
    if context then
      error(
        string.format(
          "%s\nsource map %s warp %s -> map %s warp %s",
          tostring(self.transition.error),
          tostring(context.sourceMapId),
          tostring(context.sourceWarpId),
          tostring(context.destinationMapId),
          tostring(context.destinationWarpId)
        ),
        0
      )
    else
      error(self.transition.error, 0)
    end
  end
  local completed = self.transition:consumeCompleted()
  if completed and self.incomingCalls ~= nil then
    self.incomingCalls:resetIfActive("transition")
  end
  -- A safari balls-out warp queues its entrance script only once
  -- the destination transition has committed (native sequencing).
  self:_flushPendingSafariWarpScript()
  -- A deferred safari exit close queues once its foreground freed.
  self:_flushPendingSafariExitScript()
  if completed and self.camera then
    -- The transition may finish on the same fixed tick that applies the
    -- destination stair/door arrival. Publish a settled camera pair with the
    -- completion event so the first post-transition presentation frame cannot
    -- interpolate from the pre-arrival Y history.
    self.camera:collapseRenderInterpolation()
  end
end

-- Advances the soft predicted working-set epoch at end of update, never on
-- draw. The driver owns change detection; steady-state updates only adopt
-- ready background payloads.
function FieldRuntime:_refreshPrediction()
  if self._predictionDriver == nil then
    self._predictionDriver = PredictionDriver.new()
  end
  local driver = self._predictionDriver --[[@as PredictionDriver]]
  driver:refresh(self)
end

-- Samples the host-local civil clock into the incoming-call owner once
-- per field update, never from rendering or the displayed clock. The
-- sample pauses while a higher-priority owner holds the field, matching
-- the source advancement that only runs without a field task. The one
-- returned observation then drives the field's ordered daily handlers, so a
-- day advances exactly once and a retired report is never replayed.
function FieldRuntime:_pumpIncomingClock()
  local calls = self.incomingCalls
  local session = self.session
  if calls == nil or session == nil then
    return
  end
  if session:isBattleActive() then
    return
  end
  local transition = session.transition
  if transition ~= nil and transition.phase ~= nil then
    local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
    if transition.phase ~= FieldTransition.PHASES.idle then
      return
    end
  end
  if session.mapEntryController:isActive() then
    return
  end
  if session.dialogue:isModal() then
    return
  end
  if session.applicationHost:isActive() then
    return
  end
  -- A session-owned scripted call (or map/fly open) suspends the field
  -- clock the same way the browse gear does: the source runs its ring
  -- and time tasks only outside the pokegear overlay.
  local pokegearApplications = self.pokegearApplications
  if pokegearApplications ~= nil and pokegearApplications:isActive() then
    return
  end
  local scripts = self.scripts
  local scheduler = scripts ~= nil and scripts.scheduler or nil
  if scheduler ~= nil then
    if type(scheduler.playerInputOwned) == "function" and scheduler:playerInputOwned() then
      return
    end
    if type(scheduler.foregroundEnvironmentId) == "function" and scheduler:foregroundEnvironmentId() ~= nil then
      return
    end
  end
  local sample = self.localClock:nowLocal()
  local report = calls:onFieldClock(sample)
  if type(report) ~= "table" then
    return
  end
  local FieldDailyEvents = require("game.hgss.src.field.FieldDailyEvents")
  FieldDailyEvents.apply(self, sample, report)
  -- The minute handlers run after the day handlers in source order:
  -- a positive elapsed-minute report drives the Baoba safari-call
  -- detection over the live stage var, play time, and pending flags.
  if
    report.minuteAdvance ~= nil
    and report.minuteAdvance > 0
    and report.backward ~= true
    and report.firstReportDiscarded ~= true
  then
    self:_detectBaobaCalls()
    self:_advanceContestClock(report.minuteAdvance)
  end
  -- The Shaymin form reset closes the source minute handlers
  -- (Party_TryResetShaymin in HandleMinutesPassed): unlike the ring
  -- cooldown above, the first discarded report still resets, because
  -- the source guard lives inside the ring manager only.
  if report.minuteAdvance ~= nil and report.minuteAdvance > 0 and report.backward ~= true then
    self:_resetSkyShayminAtBoundary(sample, report.minuteAdvance)
  end
end

-- Resets every Sky-form Shaymin in the party to Land form when a form
-- boundary (20:00 or 04:00) fell inside the elapsed whole minutes
-- before this live sample, exactly like Party_TryResetShaymin: the
-- minutes since the boundary compare against the elapsed window, with
-- the night boundary minute itself counting as crossed. A gated or
-- suspended span (device sleep) therefore catches up on the first
-- ungated observation, and a same-window repeat is a no-op once no Sky
-- Shaymin remains.
---@param sample LocalCivilTime the live civil sample this update took
---@param minutes integer positive elapsed whole minutes
function FieldRuntime:_resetSkyShayminAtBoundary(sample, minutes)
  local hour = sample.hour
  local boundaryMinute
  if hour >= 20 or hour < 4 then
    local nightHour = hour < 4 and hour + 24 or hour
    boundaryMinute = sample.minute + 60 * (nightHour - 20)
    if boundaryMinute >= minutes + 1 then
      return
    end
  else
    boundaryMinute = sample.minute + 60 * (hour - 4)
    if boundaryMinute >= minutes then
      return
    end
  end
  local mons = assert(self.monService, "the Shaymin reset needs the party service")
  local updates = {}
  for slot0 = 0, mons:partyCount() - 1 do
    local mon = mons:partyMon(slot0)
    if mon.species == "SHAYMIN" and mon.form == 1 then
      updates[#updates + 1] = { slot = slot0, mon = mons:ordinaryFormMon(mon) }
    end
  end
  if #updates == 0 then
    return
  end
  local preparation, reason = mons:preparePartyChanges(mons:partyRevision(), updates)
  if preparation == nil then
    error("the Shaymin form reset party staging went stale: " .. tostring(reason), 0)
  end
  preparation.publish()
end

-- Forwards one positive whole-minute report to the live contest
-- session exactly once, and claims the native time-up script dispatch
-- on the twentieth minute. The first discarded and backward samples
-- never reach here, minutes never charge before the native live flag
-- stands, and a claimed timeout never dispatches twice: the judging
-- script owns the ceremony from there. A session that already ended
-- for another reason keeps that reason and dispatches nothing.
---@param minutes integer positive elapsed whole minutes
function FieldRuntime:_advanceContestClock(minutes)
  local contest = self.bugContest
  if contest == nil or self._contestTimeoutClaimed == true then
    return
  end
  if not self:_contestLiveFlagSet() then
    return
  end
  local decision = contest:advanceMinutes(minutes)
  if type(decision) == "table" and decision.kind == "ended" and decision.reason == "time" then
    self._contestTimeoutClaimed = true
    local scheduler =
      assert(self.scripts ~= nil and self.scripts.scheduler or nil, "contest time-up requires the script scheduler")
    local composed = scheduler:resolveComposition("common.bug_contest_time_up")
    assert(composed ~= nil, "the contest time-up script resolves")
    -- The sole caller pumps the clock only while no foreground
    -- environment owns the field, so the time-up dispatch is never
    -- deferred; a foreground owner here would be a composition bug.
    assert(
      scheduler:foregroundEnvironmentId() == nil,
      "contest time-up claims only with no foreground environment owning the field"
    )
    scheduler:createForeground(composed, nil, self.session ~= nil and self.session.tick or 0)
  end
end

-- Whether the native live-hunt flag currently stands in the
-- event-state owner.
---@return boolean
function FieldRuntime:_contestLiveFlagSet()
  local events = self.eventState
  if events == nil or type(events.isFlagSet) ~= "function" then
    return false
  end
  local flagId = FieldScriptSymbols.flagsByName.FLAG_UNK_996
  if flagId == nil then
    return false
  end
  return events:isFlagSet(flagId) == true
end

-- The live-hunt context: a session owner stands and the native live
-- flag is raised. Custody alone (entry, pending choice, judging)
-- never reads as a hunt.
---@return boolean
function FieldRuntime:_contestHuntContext()
  return self.bugContest ~= nil and self:_contestLiveFlagSet()
end

-- Whether hunting itself is currently permitted: the live context
-- plus the session's own canHunt gate (active phase, no pending
-- choice, sport balls remaining). The native step check selects the
-- contest generation from the live flag alone on whatever map the
-- player stands on, so no map narrows the hunt.
---@return boolean
function FieldRuntime:_liveContestHunt()
  if not self:_contestHuntContext() then
    return false
  end
  local contest = self.bugContest --[[@as table<string, unknown>]]
  if type(contest.canHunt) ~= "function" or contest:canHunt() ~= true then
    return false
  end
  return true
end

-- GearPhoneRingManager_CheckSafariCalls over the live owners: the
-- stage var (VAR_UNK_4057), the save's play time in whole minutes,
-- and the pending Baoba trigger flags (slots 7-11 only) decide the
-- next Baoba slot, which raises through the existing pending-flag
-- owner. Only a pending Baoba trigger blocks selection, exactly
-- like the native early return; an unrelated pending call does not.
function FieldRuntime:_detectBaobaCalls()
  local zone = self.safariZone
  local calls = self.incomingCalls
  if zone == nil or calls == nil or self.pokegearCatalog == nil or type(zone.baobaTrigger) ~= "function" then
    return
  end
  local stageVar = FieldScriptSymbols.variablesByName.VAR_UNK_4057
  assert(type(stageVar) == "number", "the Baoba stage variable resolves in the symbol catalog")
  local pendingTriggers = {}
  if self.pokegearState ~= nil then
    local phone = self.pokegearState:readPhone()
    for slot = 7, 11 do
      if phone.triggers[self:_pokegearTriggerKey(slot)] == true then
        pendingTriggers[slot] = true
      end
    end
  end
  local trigger = zone:baobaTrigger({
    stage = self.eventState:getVar(stageVar),
    nationalDex = self.dexKnowledge ~= nil and self.dexKnowledge:hasNationalDex() or false,
    playTimeMinutes = math.floor(self.playTime:seconds() / 60),
    pendingTriggers = pendingTriggers,
  })
  if trigger ~= nil then
    calls:setTrigger(self:_pokegearTriggerKey(trigger), true)
  end
end

-- Admits one solo safari visit at the native reception boundary:
-- only the personal set may open, the saved layout and its immutable
-- cell variants validate through the loader before anything
-- publishes, and only then do the domain visit and the native
-- safari system flag stand together ahead of the script's warp.
-- A guest set, a duplicate admission, or a flag/visit mismatch
-- refuses before any fee-side state moves (the retail script has
-- already debited by this point only on its admitted path, so a
-- refusal here surfaces as an attributed session fault rather
-- than a partial visit). Any pre-staged boot coverage is retired:
-- it was built without the visit layout and must not survive.
---@param setId integer
---@return table<string, unknown> the visit admission facts
function FieldRuntime:beginSafariVisit(setId)
  local zone = assert(self.safariZone, "admitting a safari visit requires its zone owner")
  assert(type(setId) == "number" and setId % 1 == 0, "safari admission names a local set")
  if setId ~= 0 then
    error("safari guest admission is unavailable without linked transport", 0)
  end
  local eventState = assert(self.eventState, "safari admission requires the event-state owner")
  local flagId = FieldScriptSymbols.flagsByName.FLAG_SYS_SAFARI
  if zone:isActive() then
    -- A duplicate entry re-arms the live visit like the native entry
    -- command: the layout is already bound, so only the zone counters
    -- reset and the system flag is raised if it was missing.
    local facts = zone:begin(setId)
    eventState:setFlag(flagId)
    return facts
  end
  assert(self._pendingSafariExitScript == nil, "a deferred safari exit close still owns the previous visit")
  assert(not eventState:isFlagSet(flagId), "the safari system flag already stands without a live visit")
  local loader = assert(self.mapLoader, "safari admission requires the field map loader")
  local gender = self.playerData.profile.gender == 1 and "female" or "male"
  local facts = zone:begin(setId)
  local bindOk, bindFailure = pcall(function()
    loader:bindSafariLayout(zone:activeLayout(), { objectData = self.safariObjectData, gender = gender })
  end)
  if not bindOk then
    -- The begun visit unwinds through the real finish boundary so
    -- its deferred aging publishes exactly like any exit; the bind
    -- fault stays the reported failure even if cleanup also faults.
    pcall(function()
      self:finishSafariVisit()
    end)
    error(bindFailure, 0)
  end
  eventState:setFlag(flagId)
  self._safariBallsOutQueued = false
  if self.preparedCoverage ~= nil then
    self.preparedCoverage:release()
    self.preparedCoverage = nil
  end
  return facts
end

-- Reconciles the live visit owner with the native safari system flag
-- after each fixed tick. A warp or script clearing only the flag
-- (FieldSystem_ClearSafariSysFlag) ends the transient visit without
-- applying deferred aging or moving the saved set, so no later step,
-- encounter, save gate, or restart observes a visit the system flag
-- no longer admits.
function FieldRuntime:_reconcileSafariVisitFlag()
  local zone = self.safariZone
  if zone == nil or not zone:isActive() then
    return
  end
  local events = self.eventState
  local flagId = FieldScriptSymbols.flagsByName.FLAG_SYS_SAFARI
  if type(events) ~= "table" or type(events.isFlagSet) ~= "function" or flagId == nil then
    return
  end
  if not events:isFlagSet(flagId) then
    zone:abortVisit()
    self._safariBallsOutQueued = false
  end
end

-- Reconciles the native live-contest flag with session custody
-- after each fixed tick. The flag is raised by script only while a
-- session owns the field (registration publishes the session before
-- the script raises it, and finish clears both), so a standing flag
-- with no session is stale save state -- the native park map-init
-- script clears it only on some weekdays, long after a finish-window
-- save would otherwise keep phone and menu gating split forever.
function FieldRuntime:_reconcileBugContestFlag()
  if self.bugContest ~= nil then
    return
  end
  local events = self.eventState
  local flagId = FieldScriptSymbols.flagsByName.FLAG_UNK_996
  if
    type(events) ~= "table"
    or type(events.isFlagSet) ~= "function"
    or type(events.clearFlag) ~= "function"
    or flagId == nil
  then
    return
  end
  if events:isFlagSet(flagId) then
    events:clearFlag(flagId)
    local activeFlagId = FieldScriptSymbols.flagsByName.FLAG_BUG_CONTEST_ACTIVE
    if activeFlagId ~= nil and type(events.clearFlag) == "function" then
      events:clearFlag(activeFlagId)
    end
    self._contestTimeoutClaimed = nil
  end
end

-- Ends the live safari visit through its owner and routes the
-- deferred-aging result: an eligible flush on exit publishes its
-- changed-area list (empty when nothing moved) through the same
-- phone-owner operation the daily dispatcher uses.
---@return table<string, unknown> the visit finish facts
function FieldRuntime:finishSafariVisit()
  local zone = assert(self.safariZone, "finishing a safari visit requires its zone owner")
  local result = zone:finish()
  -- The native visit exit clears the safari system flag
  -- (ScrCmd_SafariZoneAction action one clears FLAG_SYS_SAFARI beside
  -- the zone transition); the flag lives in the one event-state owner,
  -- never a second safari-local flag namespace.
  if self.eventState ~= nil then
    self.eventState:clearFlag(FieldScriptSymbols.flagsByName.FLAG_SYS_SAFARI)
  end
  if self.mapLoader ~= nil then
    self.mapLoader:clearSafariLayout()
  end
  self._safariBallsOutQueued = false
  self._pendingSafariExitScript = nil
  if result.eligibleScan == true and self.incomingCalls ~= nil then
    self.incomingCalls:publishSafariArrangement(result.changedAreas)
  end
  return result
end

-- Admits one bug-catching contest session at the native reception
-- boundary: eligibility (weekday through the session, an able lead,
-- and storage for a kept catch when the party is full) refuses
-- before any draw or party change, then exactly one session is
-- constructed from the canonical owners and published only on
-- success. The native live flag stays the script's to raise after
-- registration; elapsed contest minutes only ever charge while it
-- stands (see _advanceContestClock).
---@param weekday integer evaluated native weekday
---@return table<string, unknown> the admission facts
function FieldRuntime:beginBugContest(weekday)
  assert(self.bugContest == nil, "a contest session already owns the field")
  if self.safariZone ~= nil and self.safariZone:isActive() then
    error("contest registration refuses inside a safari visit", 0)
  end
  local BugContest = require("libs.hgss.src.field.BugContest")
  local mons = assert(self.monService, "contest registration requires the mon service")
  assert(type(weekday) == "number" and weekday % 1 == 0, "contest registration reads a weekday")
  local count = mons:partyCount()
  assert(count >= 1, "contest registration requires a party")
  local ableLead = false
  for slot = 0, count - 1 do
    local mon = mons:partyMon(slot)
    if mon.isEgg ~= true and type(mon.condition) == "table" and mon.condition.currentHp > 0 then
      ableLead = true
      break
    end
  end
  assert(ableLead, "contest registration requires an able lead")
  if count >= 6 then
    assert(mons:boxHasSpace() == true, "contest registration requires storage for a kept catch")
  end
  local contestData =
    assert(self._encounterCatalog, "contest registration requires the encounter catalog"):bugContestData()
  local worldRng = assert(
    self.scripts ~= nil and self.scripts.worldState ~= nil and self.scripts.worldState.rng or nil,
    "contest registration draws from the world generator"
  )
  local function drawContestU16()
    return worldRng:nextRaw() % 65536
  end
  local stream = { nextU16 = drawContestU16 }
  local nationalDex = false
  if self.dexKnowledge ~= nil and type(self.dexKnowledge.hasNationalDex) == "function" then
    nationalDex = self.dexKnowledge:hasNationalDex() == true
  end
  local session = BugContest.new({
    mons = mons,
    encounterData = contestData,
    opponentData = contestData,
    stream = stream,
    weekday = weekday,
    nationalDex = nationalDex,
  })
  local admitted = session:begin(mons:partyRevision(), mons:boxRevision())
  self.bugContest = session
  self._contestTimeoutClaimed = false
  return admitted
end

-- Finishes the judged contest through its owner: the backed-up
-- roster restores with the used lead, the kept catch joins the party
-- or the PC, and Bill's PC-full opportunity raises unconditionally
-- after deletion (scrcmd_pokemon_misc.c ScrCmd_BugContestAction
-- checks it for every finish; the eligibility owner inside decides).
-- The owner clears only when closure succeeded, so an impossible
-- finish keeps custody (and its save protection) instead of
-- deleting the held catch.
---@return table<string, unknown> the finish facts
function FieldRuntime:finishBugContest()
  local contest = assert(self.bugContest, "finishing a contest requires its session owner")
  local mons = assert(self.monService, "finishing a contest requires the mon service")
  local result = contest:finish(mons:partyRevision(), mons:boxRevision())
  self.bugContest = nil
  self._contestTimeoutClaimed = nil
  -- The live flag belongs to the hunt custody that just closed; the
  -- judging script clears its own script-active flag around this
  -- boundary, and no later script line raises the live flag again.
  if self.eventState ~= nil and type(self.eventState.clearFlag) == "function" then
    local flagId = FieldScriptSymbols.flagsByName.FLAG_UNK_996
    if flagId ~= nil then
      self.eventState:clearFlag(flagId)
    end
  end
  self:_raiseBillPcFullCall()
  return result
end

-- Bill's PC-full call opportunity over the live owners, raised at
-- every successful contest deletion (the native finish boundary).
-- Only the Bill leg runs here; Oak progress stays with committed-
-- battle settlement.
function FieldRuntime:_raiseBillPcFullCall()
  local calls = self.incomingCalls
  if calls == nil or self.pokegearState == nil then
    return
  end
  local mons = assert(self.monService, "Bill's call reads the live PC boxes")
  local contacts = self.pokegearState:readPhone().contacts
  self:_raiseBillPcFullTrigger(calls, contacts, mons)
end

-- The one Bill PC-full condition over already-resolved live owners:
-- Bill registered, his got-call flag clear, and no empty PC box slot.
---@param calls table<string, unknown> incoming-call owner
---@param contacts table<string, unknown> registered phone contacts by trigger slot
---@param mons table<string, unknown> live mon service
function FieldRuntime:_raiseBillPcFullTrigger(calls, contacts, mons)
  if
    contacts[self:_pokegearTriggerContact(3)] ~= nil
    and not self.eventState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_SYS_GOT_BILL_PC_FULL_CALL)
    and mons:boxHasSpace() == false
  then
    calls:setTrigger(self:_pokegearTriggerKey(3), true)
  end
end

-- Every semantic-input entry point below needs the same live-input guard;
-- factored so the assertion text stays in one place. Returns the input
-- component so a call site can chain straight into it.
local function requireLiveInput(self)
  return assert(self.input, "field runtime is disposed")
end

-- A menu direction names the same physical edge as the field direction it
-- maps to: the input owner feeds both lanes from one press, exactly like a
-- keyboard or stick host does, so a host driving semantic input may name
-- either vocabulary.
local RUNTIME_MENU_DIRECTIONS = { up = "north", down = "south", left = "west", right = "east" }

-- Semantic input keeps the non-rendering runtime independent of keyboard and
-- gamepad event translation. Hosts drive these edges directly.
---@param direction string
function FieldRuntime:press(direction)
  requireLiveInput(self):press(RUNTIME_MENU_DIRECTIONS[direction] or direction)
end

---@param direction string
function FieldRuntime:release(direction)
  requireLiveInput(self):release(RUNTIME_MENU_DIRECTIONS[direction] or direction)
end

function FieldRuntime:pressAction()
  requireLiveInput(self):pressAction("runtime")
end

function FieldRuntime:releaseAction()
  requireLiveInput(self):releaseAction("runtime")
end

function FieldRuntime:pressCancel()
  requireLiveInput(self):pressCancel("runtime")
end

function FieldRuntime:releaseCancel()
  requireLiveInput(self):releaseCancel("runtime")
end

function FieldRuntime:pressMenu()
  requireLiveInput(self):pressMenu("runtime")
end

function FieldRuntime:releaseMenu()
  requireLiveInput(self):releaseMenu("runtime")
end

---@param prepare fun(iconKeys: string[]): boolean, string? presented icon preparation
---@param cancel fun() presented preparation release
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindPartyIconPreparation(prepare, cancel)
  assert(type(prepare) == "function", "icon preparation binding requires its prepare function")
  assert(type(cancel) == "function", "icon preparation binding requires its cancel function")
  assert(self._partyIconPreparation == nil, "one party preparation binding owns the presented lifetime")
  self._partyIconBindingId = (self._partyIconBindingId or 0) + 1
  self._partyIconPreparation = { id = self._partyIconBindingId, prepare = prepare, cancel = cancel }
  return self._partyIconBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement presentation, and party factories created after disposal
-- fail at launch instead of drawing without icons.
---@param binding integer binding identity from bindPartyIconPreparation
function FieldRuntime:unbindPartyIconPreparation(binding)
  local current = self._partyIconPreparation
  if current ~= nil and current.id == binding then
    self._partyIconPreparation = nil
  end
end

-- Binds the per-launch presented-battle factory.
---@param factory fun(descriptor: table<string, unknown>): table<string, unknown>
---@return integer binding identity
function FieldRuntime:bindBattlePresentation(factory)
  return self.battleCoordinator:bindBattlePresentation(factory)
end

---@param binding integer binding identity
function FieldRuntime:unbindBattlePresentation(binding)
  local coordinator = self.battleCoordinator
  if coordinator ~= nil then
    coordinator:unbindBattlePresentation(binding)
  end
end

-- Installs the field summary preparation factory for the presented
-- lifetime: the logical composition resolves it per summary open because
-- presentation resources postdate the menu factories. The runtime owns
-- no graphics here, only the acquire callback plus its binding identity.
---@param acquire fun(): table<string, unknown> per-open summary lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindSummaryPreparation(acquire)
  assert(type(acquire) == "function", "summary preparation binding requires its acquire function")
  assert(self._summaryPreparation == nil, "one summary preparation binding owns the presented lifetime")
  self._summaryBindingId = (self._summaryBindingId or 0) + 1
  self._summaryPreparation = { id = self._summaryBindingId, acquire = acquire }
  return self._summaryBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and summary factories created after disposal fail
-- at launch instead of presenting without preparation.
---@param binding integer binding identity from bindSummaryPreparation
function FieldRuntime:unbindSummaryPreparation(binding)
  local current = self._summaryPreparation
  if current ~= nil and current.id == binding then
    self._summaryPreparation = nil
  end
end

-- Installs the field word editor preparation factory for the presented
-- lifetime: the logical composition resolves it per editor open because
-- presentation resources postdate the menu factories. The runtime owns no
-- graphics here, only the acquire callback plus its binding identity.
---@param acquire fun(): table<string, unknown> per-open editor lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindEasyChatPreparation(acquire)
  assert(type(acquire) == "function", "word editor preparation binding requires its acquire function")
  assert(self._easyChatPreparation == nil, "one word editor preparation binding owns the presented lifetime")
  self._easyChatBindingId = (self._easyChatBindingId or 0) + 1
  self._easyChatPreparation = { id = self._easyChatBindingId, acquire = acquire }
  return self._easyChatBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and editor factories created after disposal fail
-- at launch instead of presenting without preparation.
---@param binding integer binding identity from bindEasyChatPreparation
function FieldRuntime:unbindEasyChatPreparation(binding)
  local current = self._easyChatPreparation
  if current ~= nil and current.id == binding then
    self._easyChatPreparation = nil
  end
end

-- Installs the field Safari area customizer preparation factory for
-- the presented lifetime, mirroring the word editor binding: the
-- runtime owns no graphics here, only the acquire callback plus its
-- binding identity.
---@param acquire fun(): table<string, unknown> per-open customizer lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindSafariAreaCustomizerPreparation(acquire)
  assert(type(acquire) == "function", "area customizer preparation binding requires its acquire function")
  assert(self._safariAreaCustomizerPreparation == nil, "one customizer preparation binding owns the presented lifetime")
  self._safariAreaCustomizerBindingId = (self._safariAreaCustomizerBindingId or 0) + 1
  self._safariAreaCustomizerPreparation = { id = self._safariAreaCustomizerBindingId, acquire = acquire }
  return self._safariAreaCustomizerBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and customizer factories created after disposal
-- fail at launch instead of presenting without preparation.
---@param binding integer binding identity from bindSafariAreaCustomizerPreparation
function FieldRuntime:unbindSafariAreaCustomizerPreparation(binding)
  local current = self._safariAreaCustomizerPreparation
  if current ~= nil and current.id == binding then
    self._safariAreaCustomizerPreparation = nil
  end
end

-- Installs the field Safari decoration preparation factory for the
-- presented lifetime, mirroring the customizer binding.
---@param acquire fun(): table<string, unknown> per-open decoration lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindSafariDecorationPreparation(acquire)
  assert(type(acquire) == "function", "decoration preparation binding requires its acquire function")
  assert(self._safariDecorationPreparation == nil, "one decoration preparation binding owns the presented lifetime")
  self._safariDecorationBindingId = (self._safariDecorationBindingId or 0) + 1
  self._safariDecorationPreparation = { id = self._safariDecorationBindingId, acquire = acquire }
  return self._safariDecorationBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and decoration factories created after disposal
-- fail at launch instead of presenting without preparation.
---@param binding integer binding identity from bindSafariDecorationPreparation
function FieldRuntime:unbindSafariDecorationPreparation(binding)
  local current = self._safariDecorationPreparation
  if current ~= nil and current.id == binding then
    self._safariDecorationPreparation = nil
  end
end

-- Installs the field Alph inscription preparation factory for the
-- presented lifetime, mirroring the customizer binding.
---@param acquire fun(): table<string, unknown> per-open inscription lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindAlphInscriptionPreparation(acquire)
  assert(type(acquire) == "function", "inscription preparation binding requires its acquire function")
  assert(self._alphInscriptionPreparation == nil, "one inscription preparation binding owns the presented lifetime")
  self._alphInscriptionBindingId = (self._alphInscriptionBindingId or 0) + 1
  self._alphInscriptionPreparation = { id = self._alphInscriptionBindingId, acquire = acquire }
  return self._alphInscriptionBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and inscription factories created after disposal
-- fail at launch instead of presenting without preparation.
---@param binding integer binding identity from bindAlphInscriptionPreparation
function FieldRuntime:unbindAlphInscriptionPreparation(binding)
  local current = self._alphInscriptionPreparation
  if current ~= nil and current.id == binding then
    self._alphInscriptionPreparation = nil
  end
end

-- Installs the field photographer capture preparation factory for the
-- presented lifetime, mirroring the inscription binding.
---@param acquire fun(): table<string, unknown> per-open capture lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindPhotoCapturePreparation(acquire)
  assert(type(acquire) == "function", "capture preparation binding requires its acquire function")
  assert(self._photoCapturePreparation == nil, "one capture preparation binding owns the presented lifetime")
  self._photoCaptureBindingId = (self._photoCaptureBindingId or 0) + 1
  self._photoCapturePreparation = { id = self._photoCaptureBindingId, acquire = acquire }
  return self._photoCaptureBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and capture factories created after disposal
-- fail at launch instead of presenting without preparation.
---@param binding integer binding identity from bindPhotoCapturePreparation
function FieldRuntime:unbindPhotoCapturePreparation(binding)
  local current = self._photoCapturePreparation
  if current ~= nil and current.id == binding then
    self._photoCapturePreparation = nil
  end
end

-- Installs the field Alph picture-puzzle preparation factory for
-- the presented lifetime, mirroring the inscription binding.
---@param acquire fun(): table<string, unknown> per-open puzzle lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindAlphPuzzlePreparation(acquire)
  assert(type(acquire) == "function", "puzzle preparation binding requires its acquire function")
  assert(self._alphPuzzlePreparation == nil, "one puzzle preparation binding owns the presented lifetime")
  self._alphPuzzleBindingId = (self._alphPuzzleBindingId or 0) + 1
  self._alphPuzzlePreparation = { id = self._alphPuzzleBindingId, acquire = acquire }
  return self._alphPuzzleBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and puzzle factories created after disposal
-- fail at launch instead of presenting without preparation.
---@param binding integer binding identity from bindAlphPuzzlePreparation
function FieldRuntime:unbindAlphPuzzlePreparation(binding)
  local current = self._alphPuzzlePreparation
  if current ~= nil and current.id == binding then
    self._alphPuzzlePreparation = nil
  end
end

-- Installs the field Unown Report preparation factory for the
-- presented lifetime, mirroring the puzzle binding.
---@param acquire fun(): table<string, unknown> per-open report lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindUnownReportPreparation(acquire)
  assert(type(acquire) == "function", "report preparation binding requires its acquire function")
  assert(self._unownReportPreparation == nil, "one report preparation binding owns the presented lifetime")
  self._unownReportBindingId = (self._unownReportBindingId or 0) + 1
  self._unownReportPreparation = { id = self._unownReportBindingId, acquire = acquire }
  return self._unownReportBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and report factories created after disposal
-- fail at launch instead of presenting without preparation.
---@param binding integer binding identity from bindUnownReportPreparation
function FieldRuntime:unbindUnownReportPreparation(binding)
  local current = self._unownReportPreparation
  if current ~= nil and current.id == binding then
    self._unownReportPreparation = nil
  end
end

-- Installs the field Berry Pots preparation factory for the
-- presented lifetime, mirroring the report binding.
---@param acquire fun(): table<string, unknown> per-open planter lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindBerryPotsPreparation(acquire)
  assert(type(acquire) == "function", "planter preparation binding requires its acquire function")
  assert(self._berryPotsPreparation == nil, "one planter preparation binding owns the presented lifetime")
  self._berryPotsBindingId = (self._berryPotsBindingId or 0) + 1
  self._berryPotsPreparation = { id = self._berryPotsBindingId, acquire = acquire }
  return self._berryPotsBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and planter factories created after disposal
-- fail at launch instead of presenting without preparation.
---@param binding integer binding identity from bindBerryPotsPreparation
function FieldRuntime:unbindBerryPotsPreparation(binding)
  local current = self._berryPotsPreparation
  if current ~= nil and current.id == binding then
    self._berryPotsPreparation = nil
  end
end

-- The standing-cell presentation and model keys a safari object
-- candidate touches: the one area whose records differ from the
-- live personal set, and every model that area's candidate records
-- project. Pure derivation over the detached candidate.
---@param candidate table<string, unknown> zone candidate with a detached set
---@return table<string, unknown>? presentation, string[] modelKeys
local function safariCandidatePresentation(self, candidate)
  local coverage = self.physicalCoverage
  if coverage == nil or type(coverage.safariPresentationAt) ~= "function" then
    return nil, {}
  end
  local zone = assert(self.safariZone, "safari object preparation requires the safari zone owner")
  local current = zone:personalSet()
  local candidateAreas = candidate.set.areas --[[@as table[] ]]
  local currentAreas = current.areas --[[@as table[] ]]
  local gender = self.playerData.profile.gender == 1 and "female" or "male"
  for slot = 1, 6 do
    local candidateObjects = candidateAreas[slot].objects
    local currentObjects = currentAreas[slot].objects
    local differs = #candidateObjects ~= #currentObjects
    if not differs then
      for index, record in ipairs(candidateObjects) do
        local live = currentObjects[index]
        if record.id ~= live.id or record.x ~= live.x or record.y ~= live.y or record.z ~= live.z then
          differs = true
          break
        end
      end
    end
    if differs then
      local modelKeys = {}
      local seen = {}
      for _, record in ipairs(candidateObjects) do
        local config = zone:objectConfig(record.id)
        local modelKey = config.modelKey
        if gender == "female" and config.femaleModelKey ~= nil then
          modelKey = config.femaleModelKey
        end
        if not seen[modelKey] then
          seen[modelKey] = true
          modelKeys[#modelKeys + 1] = modelKey
        end
      end
      local presentation = coverage:safariPresentationAt(1 + (slot - 1) % 3, 1 + math.floor((slot - 1) / 3))
      return presentation, modelKeys
    end
  end
  return nil, {}
end

-- Begins cooperative preparation of one safari object candidate:
-- the new models the touched cell has not realized enroll through
-- the scene lane's nonblocking path, one poll per advance, under
-- the caller's cover and before any world or domain mutation.
-- Advancing returns readiness; retiring rolls every uncommitted
-- enrollment back out of the standing cell's pool. A headless or
-- already-enrolled candidate is ready immediately.
---@param candidate table<string, unknown> zone candidate with a detached set
---@return table<string, unknown> prep { advance: fun(): boolean, retire: fun() }
function FieldRuntime:beginSafariObjectPreparation(candidate)
  assert(type(candidate) == "table" and type(candidate.set) == "table", "safari preparation requires its candidate")
  local presentation, modelKeys = safariCandidatePresentation(self, candidate)
  if presentation == nil or type(presentation.tryEnrollSafariModel) ~= "function" then
    local function readyNow()
      return true
    end
    local function retireNothing() end
    return { advance = readyNow, retire = retireNothing }
  end
  local retired = false
  local function advanceEnrollments()
    for _, modelKey in ipairs(modelKeys) do
      if not presentation:tryEnrollSafariModel(modelKey) then
        return false
      end
    end
    return true
  end
  local function retireEnrollments()
    if retired then
      return
    end
    retired = true
    if type(presentation.retireSafariEnrollments) == "function" then
      presentation:retireSafariEnrollments()
    end
  end
  return { advance = advanceEnrollments, retire = retireEnrollments }
end

-- Publishes one validated safari object candidate as one
-- transaction across the zone record and the live world: the
-- candidate layout binds and every touched cell re-derives its
-- projection (the coverage refresh itself is atomic), and only
-- then does the zone candidate publish. A failure at any point
-- rolls the world back to the pre-edit layout under the same
-- atomic refresh and preserves the primary error; the saved set,
-- loader binding, collision, and visible props keep describing
-- the previous object set together. Object-only edits keep the
-- terrain layout index stable (the loader reuses the selected
-- index when area types are unchanged).
---@param candidate table<string, unknown> zone candidate with a detached set
---@return table<string, unknown> the published operation result
function FieldRuntime:publishSafariObjectCandidate(candidate)
  assert(type(candidate) == "table" and type(candidate.set) == "table", "safari object staging requires its candidate")
  assert(candidate:isCurrent(), "a stale safari object candidate cannot stage")
  local loader = assert(self.mapLoader, "safari object staging requires the field map loader")
  local zone = assert(self.safariZone, "safari object staging requires the safari zone owner")
  local gender = self.playerData.profile.gender == 1 and "female" or "male"
  local context = { objectData = self.safariObjectData, gender = gender }
  local previousLayout = zone:activeLayout()
  local coverage = self.physicalCoverage
  -- Resolved before the transaction: after a successful publish
  -- the candidate no longer differs from the live set.
  local touchedPresentation = safariCandidatePresentation(self, candidate)
  local result = nil
  local ok, failure = pcall(function()
    loader:bindSafariLayout(candidate.set, context)
    if coverage ~= nil then
      coverage:refreshSafariProjection()
    end
    result = candidate:publish()
  end)
  if ok then
    -- The published lane owns its enrollments now: their
    -- retirement snapshots lapse with the transaction.
    if touchedPresentation ~= nil and type(touchedPresentation.commitSafariEnrollments) == "function" then
      touchedPresentation:commitSafariEnrollments()
    end
    return assert(result, "a published safari candidate returns its result")
  end
  -- A refused candidate releases every uncommitted enrollment
  -- before the world rolls back, so the pool keeps exactly the
  -- resources the surviving generation owns.
  if touchedPresentation ~= nil and type(touchedPresentation.retireSafariEnrollments) == "function" then
    touchedPresentation:retireSafariEnrollments()
  end
  local rollbackFailure = nil
  local rollbackOk, rollbackErr = pcall(function()
    loader:bindSafariLayout(previousLayout, context)
    if coverage ~= nil then
      coverage:refreshSafariProjection()
    end
  end)
  if not rollbackOk then
    rollbackFailure = tostring(rollbackErr)
  end
  if rollbackFailure ~= nil then
    error(tostring(failure) .. "; safari world rollback: " .. rollbackFailure, 0)
  end
  error(failure, 0)
end

-- Installs the field card game preparation factory for the presented
-- lifetime: the card game factory resolves it per open because
-- presentation resources postdate the menu factories. The runtime owns
-- no graphics here, only the acquire callback plus its binding identity.
---@param acquire fun(): table<string, unknown> per-open card game lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindVoltorbFlipPreparation(acquire)
  assert(type(acquire) == "function", "card game preparation binding requires its acquire function")
  assert(self._voltorbFlipPreparation == nil, "one card game preparation binding owns the presented lifetime")
  self._voltorbFlipBindingId = (self._voltorbFlipBindingId or 0) + 1
  self._voltorbFlipPreparation = { id = self._voltorbFlipBindingId, acquire = acquire }
  return self._voltorbFlipBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and card game factories created after disposal
-- fail at launch instead of presenting without preparation.
---@param binding integer binding identity from bindVoltorbFlipPreparation
function FieldRuntime:unbindVoltorbFlipPreparation(binding)
  local current = self._voltorbFlipPreparation
  if current ~= nil and current.id == binding then
    self._voltorbFlipPreparation = nil
  end
end

-- Installs the care presentation factory for the presented lifetime: the
-- gameplay host resolves it per application because presentation resources
-- postdate the runtime. A headless composition installs nothing, so the scene
-- runs its source frames with no renderer.
---@param acquire fun(request: table<string, unknown>): table<string, unknown>
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindPokemonCarePresentation(acquire)
  assert(type(acquire) == "function", "care presentation binding requires its acquire function")
  assert(self._pokemonCarePresentation == nil, "one care presentation binding owns the presented lifetime")
  self._pokemonCareBindingId = (self._pokemonCareBindingId or 0) + 1
  self._pokemonCarePresentation = { id = self._pokemonCareBindingId, acquire = acquire }
  return self._pokemonCareBindingId
end

-- Removes only the matching binding: a stale unbind never drops a replacement
-- owner.
---@param binding integer binding identity from bindPokemonCarePresentation
function FieldRuntime:unbindPokemonCarePresentation(binding)
  local current = self._pokemonCarePresentation
  if current ~= nil and current.id == binding then
    self._pokemonCarePresentation = nil
  end
end

-- Acquires one care presentation lease through the installed binding, or nil
-- when this composition presents nothing.
---@param request table<string, unknown> care application request
---@return table<string, unknown>? presentation lease
function FieldRuntime:acquirePokemonCarePresentation(request)
  local binding = self._pokemonCarePresentation
  if binding == nil then
    return nil
  end
  return binding.acquire(request)
end

-- Acquires one summary preparation lease through the installed binding, or
-- nil when this composition presents nothing. The script-owned Summary and
-- reminder children resolve their presentation through the same owner the
-- menus use, so no second summary family is realized.
---@return table<string, unknown>? presentation lease
function FieldRuntime:acquireSummaryPreparation()
  local binding = self._summaryPreparation
  if binding == nil then
    return nil
  end
  return binding.acquire()
end

-- Installs the Mail stationery preparation factory for the presented
-- lifetime: the logical composition resolves it per Mail open because
-- presentation resources postdate the menu factories. The runtime owns no
-- graphics here, only the acquire callback plus its binding identity.
---@param prepare fun(status: table<string, unknown>): boolean, string? per-open Mail preparation
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindMailPreparation(prepare)
  assert(type(prepare) == "function", "mail preparation binding requires its prepare function")
  assert(self._mailPreparation == nil, "one mail preparation binding owns the presented lifetime")
  self._mailBindingId = (self._mailBindingId or 0) + 1
  self._mailPreparation = { id = self._mailBindingId, prepare = prepare }
  return self._mailBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and Mail factories created after disposal fail at
-- launch instead of presenting without preparation.
---@param binding integer binding identity from bindMailPreparation
function FieldRuntime:unbindMailPreparation(binding)
  local current = self._mailPreparation
  if current ~= nil and current.id == binding then
    self._mailPreparation = nil
  end
end

-- Installs the evolution presentation factory for the presented lifetime:
-- the menu composition resolves it per evolution scene because the battle
-- presentation owner postdates the menu factories. The runtime owns no
-- graphics here, only the acquire callback plus its binding identity.
---@param acquire fun(sceneId: string): { assets: FieldEvolutionAssets, splRandomState: table<string, integer> } per-scene lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindEvolutionPresentation(acquire)
  assert(type(acquire) == "function", "evolution presentation binding requires its acquire function")
  assert(self._evolutionPresentation == nil, "one evolution presentation binding owns the presented lifetime")
  self._evolutionBindingId = (self._evolutionBindingId or 0) + 1
  self._evolutionPresentation = { id = self._evolutionBindingId, acquire = acquire }
  return self._evolutionBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner.
---@param binding integer binding identity from bindEvolutionPresentation
function FieldRuntime:unbindEvolutionPresentation(binding)
  local current = self._evolutionPresentation
  if current ~= nil and current.id == binding then
    self._evolutionPresentation = nil
  end
end

-- Installs the field pokedex preparation factory for the presented
-- lifetime: the logical composition resolves it per pokedex open because
-- presentation resources postdate the menu factories. The runtime owns no
-- graphics here, only the acquire callback plus its binding identity.
---@param acquire fun(options: table<string, unknown>): table<string, unknown> per-open pokedex lease factory
---@return integer binding identity for the presented lifetime
function FieldRuntime:bindPokedexPreparation(acquire)
  assert(type(acquire) == "function", "pokedex preparation binding requires its acquire function")
  assert(self._pokedexPreparation == nil, "one pokedex preparation binding owns the presented lifetime")
  self._pokedexBindingId = (self._pokedexBindingId or 0) + 1
  self._pokedexPreparation = { id = self._pokedexBindingId, acquire = acquire }
  return self._pokedexBindingId
end

-- Removes only the matching binding: a stale unbind never drops a
-- replacement owner, and pokedex factories created after disposal fail
-- at launch instead of presenting without preparation.
---@param binding integer binding identity from bindPokedexPreparation
function FieldRuntime:unbindPokedexPreparation(binding)
  local current = self._pokedexPreparation
  if current ~= nil and current.id == binding then
    self._pokedexPreparation = nil
  end
end

---@class FieldShortcuts
---@field runningShoes { locked: boolean }? the toggle, while the shoes are owned and usable
---@field registeredItems string[] the registered items' icon keys in slot order

-- Whether the closed-HUD MENU button has any source-present action to open:
-- the seven Start Menu unlock facts (the Mom opening grants Bag plus the
-- right column). A missing world owner cannot lock the field, so headless
-- compositions without that owner stay admissible.
---@return boolean
function FieldRuntime:closedHudMenuUnlocked()
  local scripts = self.scripts
  local world = scripts ~= nil and scripts.worldState or nil
  if world == nil then
    return true
  end
  local flags = FieldScriptSymbols.flagsByName
  local unlockIds = {
    flags.FLAG_GOT_POKEDEX,
    flags.FLAG_GOT_BAG,
    flags.FLAG_GOT_TRAINER_CARD,
    flags.FLAG_GOT_SAVE_BUTTON,
    flags.FLAG_GOT_OPTIONS_BUTTON,
    flags.FLAG_GOT_STARTER,
    flags.FLAG_GOT_POKEGEAR,
  }
  for _, id in ipairs(unlockIds) do
    if type(id) == "number" and world:isFlagSet(id) then
      return true
    end
  end
  return false
end

-- The live shortcut state the start menu and the closed-menu cluster draw:
-- the Running Shoes toggle while the shoes are owned and the avatar is not
-- cycling, and the registered items' icon keys in slot order.
---@return FieldShortcuts
function FieldRuntime:fieldShortcuts()
  local progression = PlayerProgression.new(self.playerData.profile)
  local runningShoes = nil
  if progression:hasRunningShoes() and self.playerAvatar:durableState() ~= "cycling" then
    runningShoes = { locked = progression:runningShoesLock() }
  end
  local catalog = self.bagService:catalog()
  local registeredItems = {}
  -- Inside a live contest hunt the registered quick items hide from
  -- the closed menu (the source layout carries none); the bag
  -- registration itself stays untouched. The native layout is
  -- flag-selected, so custody (not huntability) hides them.
  if not self:_contestHuntContext() then
    for slot, itemKey in ipairs(self.bagService:registeredItems()) do
      registeredItems[slot] = catalog:item(itemKey).icon
    end
  end
  return { runningShoes = runningShoes, registeredItems = registeredItems }
end

-- Flips the Running Shoes auto-run lock, as the shoes shortcut does.
function FieldRuntime:toggleRunningShoesLock()
  PlayerProgression.new(self.playerData.profile):toggleRunningShoesLock()
end

---@param rememberedActionId string?
---@return StartMenuState? nil when the source has no present actions
function FieldRuntime:_composeStartMenu(rememberedActionId)
  return self.menuComposer:composeStartMenu(rememberedActionId)
end

---@param activeGame table<string, unknown>
---@param loadedGame table<string, unknown>?
function FieldRuntime:_composeBag(activeGame, loadedGame)
  self.menuComposer:composeBag(activeGame, loadedGame)
end

---@param cacheFs table<string, unknown> version cache reader for cited spawn landings
function FieldRuntime:_composePartyMenu(cacheFs)
  self.menuComposer:composePartyMenu(cacheFs)
end

---@return table<string, unknown>
function FieldRuntime:_menuPlayerPort()
  return self.menuComposer:menuPlayerPort()
end

---@return fun(): table<string, unknown>
function FieldRuntime:_menuFieldSources()
  return self.menuComposer:menuFieldSources()
end

---@param cacheFs table<string, unknown>
function FieldRuntime:_composeFollowerTransition(cacheFs)
  self.menuComposer:composeFollowerTransition(cacheFs)
end

---@param audio table<string, unknown>
function FieldRuntime:_composePokemonCenterHeal(audio)
  local definition = assert(
    self.fieldEntranceIndicatorAsset.effects.pokemon_center_heal,
    "field-effect cache is missing pokemon_center_heal"
  )
  local ballModel = assert(definition.models[1], "healing ball model is missing")
  local ballFrameCount
  for _, clip in ipairs(ballModel.animations) do
    if clip.name == definition.ballAnimation or clip.id == definition.ballAnimation then
      ballFrameCount = clip.frameCount
      break
    end
  end
  assert(type(ballFrameCount) == "number" and ballFrameCount > 0, "healing ball animation is missing")
  local function currentMap()
    return self.session and self.session.currentMap or self.runtimeMap
  end
  local function exactPlacement(mapProps, modelKey)
    local match
    for _, placement in ipairs(mapProps.placements) do
      if placement.modelKey == modelKey then
        assert(match == nil, "healing model key resolves to multiple map placements")
        match = placement
      end
    end
    return assert(match, "healing model key has no placement on the active map")
  end
  local function timer(frameCount)
    local remaining = frameCount
    local function updateFixed()
      remaining = math.max(0, remaining - 1)
    end
    local function isFinished()
      return remaining == 0
    end
    local function release() end
    return {
      updateFixed = updateFixed,
      isFinished = isFinished,
      release = release,
    }
  end
  local function headlessBallFactory(_, _, _)
    local remaining = ballFrameCount
    local started = false
    local function startAnimation()
      started = true
    end
    local function updateFixed()
      if started then
        remaining = math.max(0, remaining - 1)
      end
    end
    local function isFinished()
      return started and remaining == 0
    end
    local function dispose() end
    return {
      startAnimation = startAnimation,
      updateFixed = updateFixed,
      isFinished = isFinished,
      dispose = dispose,
    }
  end
  local Flow = require("libs.hgss.src.field.PokemonCenterHealFlow")
  self.pokemonCenterHealDefinition = definition
  local function mapId()
    local map = currentMap()
    return map and map.mapId
  end
  local function resolveAnchor()
    local map = assert(currentMap(), "healing requires an active map")
    local mapProps = assert(map.mapProps, "healing requires map props")
    local anchorPlacement = exactPlacement(mapProps, definition.anchorModelKey)
    local machinePlacement = exactPlacement(mapProps, definition.machineModelKey)
    local machine = assert(mapProps:prop(machinePlacement.placementIndex), "healing machine prop is missing")
    local transform = assert(anchorPlacement.transform, "healing anchor transform is missing")
    local function startAnimation(_, animation)
      local playback = machine:play(animation, { loopMode = "once" })
      if playback == nil then
        return timer(definition.machineAnimationFrameCount)
      end
      local function updateFixed() end
      local function isFinished()
        return machine:isFinished(animation) == true
      end
      local function release()
        machine:stop(animation)
      end
      return {
        updateFixed = updateFixed,
        isFinished = isFinished,
        release = release,
      }
    end
    return {
      position = { x = transform[13], y = transform[14], z = transform[15] },
      startAnimation = startAnimation,
    }
  end
  self.pokemonCenterHeal = Flow.new({
    definition = definition,
    mapId = mapId,
    resolveAnchor = resolveAnchor,
    spawnBall = headlessBallFactory,
    audio = audio,
  })
end

---@param cacheFs unknown
---@param restoredAudio table<string, unknown>? the restored save's audio bucket, when resuming
---@param world table<string, unknown> the selected world catalog borrowed from the field map loader
---@return table<string, unknown> audioService the GameSound instance, or the injected recording adapter
function FieldRuntime:_composeAudio(cacheFs, restoredAudio, world)
  return self.menuComposer:composeAudio(cacheFs, restoredAudio, world)
end

-- Materialize pending avatar transitions: apply them in source order through
-- the transition owner, swap the player visual when the graphic changed, and
-- play the ordered sound intents through the field audio service. The owner
-- holds all durable/visual/pending state; the runtime keeps no copy.
---@return { spriteId: integer, spriteChanged: boolean, sounds: string[] }
function FieldRuntime:applyAvatarTransitions()
  local avatar = assert(self.playerAvatar, "field runtime has no avatar transition owner")
  local before = avatar:durableState()
  local result = avatar:applyTransitions()
  if result.spriteChanged then
    assert(self.playerVisual, "field runtime has no player visual"):setAvatar(result.spriteId)
  end
  if self.audio ~= nil and avatar:durableState() ~= before then
    self.audio:syncTraversalMusic()
  end
  if #result.sounds > 0 then
    local audio = self.audio or (self.scriptHosts and self.scriptHosts.audio)
    assert(audio and type(audio.play) == "function", "field avatar transition audio host required")
    for _, symbol in ipairs(result.sounds) do
      audio:play(symbol)
    end
  end
  return result
end

-- Capture the current field session for the explicit-save owner. This boundary
-- only builds and validates a snapshot; publication belongs to storage.
---@return table<string, unknown>? snapshot
---@return string|table<string, unknown>? reason validation or stability failure
---@param allowMenu boolean?
function FieldRuntime:_captureGameSave(allowMenu)
  return assert(self.saveCoordinator, "field runtime has no save coordinator"):capture(allowMenu == true)
end

function FieldRuntime:captureGameSave()
  return self:_captureGameSave(false)
end

-- A script-owned application's presentation failure freezes the field, so
-- release the foreground script environment that owns its task (or the
-- application host itself when no environment does) before publishing the
-- terminal error.
---@param reason string
---@param host PcApplicationHost|EasyChatScriptHost|PokemonCareScriptHost|SafariAreaCustomizerScriptHost|SafariDecorationScriptHost|VoltorbFlipScriptHost|AlphInscriptionHost|PhotoCaptureHost|AlphPuzzleScriptHost|UnownReportScriptHost|nil
function FieldRuntime:_failApplicationPresentation(reason, host)
  assert(type(reason) == "string" and reason ~= "", "application presentation failure needs a diagnostic")
  local scheduler = assert(self.session.scriptScheduler, "field session owns its script scheduler")
  local environmentId = scheduler:foregroundEnvironmentId()
  local combined = reason
  if environmentId ~= nil then
    scheduler:cancelEnvironment(environmentId, reason)
  elseif host ~= nil then
    local cleanupFailure = host:cancel(reason)
    if cleanupFailure ~= nil then
      combined = reason .. "; close: " .. tostring(cleanupFailure)
    end
  end
  error(combined, 0)
end

---@param reason string
function FieldRuntime:failPcApplicationPresentation(reason)
  self:_failApplicationPresentation(reason, self.pcApplicationHost)
end

---@param reason string
function FieldRuntime:failEasyChatPresentation(reason)
  self:_failApplicationPresentation(reason, self.easyChatScriptHost)
end

---@param reason string
function FieldRuntime:failSafariAreaCustomizerPresentation(reason)
  self:_failApplicationPresentation(reason, self.safariAreaCustomizerScriptHost)
end

---@param reason string
function FieldRuntime:failAlphInscriptionPresentation(reason)
  self:_failApplicationPresentation(reason, self.alphInscriptionHost)
end

---@param reason string
function FieldRuntime:failPhotoCapturePresentation(reason)
  self:_failApplicationPresentation(reason, self.photoCaptureHost)
end

---@param reason string
function FieldRuntime:failAlphPuzzlePresentation(reason)
  self:_failApplicationPresentation(reason, self.alphPuzzleHost)
end

---@param reason string
function FieldRuntime:failUnownReportPresentation(reason)
  self:_failApplicationPresentation(reason, self.unownReportHost)
end

function FieldRuntime:failSafariDecorationPresentation(reason)
  self:_failApplicationPresentation(reason, self.safariDecorationScriptHost)
end

-- The warm native-shortcut launch bound to this live field: admitted only
-- at a settled idle field (no foreground script, modal application,
-- battle, or transition) through the ordinary application-script route,
-- so the child opens exactly like the PC-originated one and returns to
-- the same field. A busy or ineligible field refuses without mutation
-- and the intent is retired, never queued to steal later control.
---@return { ok: boolean, reason: string? }
function FieldRuntime:requestPokewalkerLaunch()
  local function refuse(reason)
    self._walkerLaunchRefusal = reason
    -- Player-visible feedback for the consumed warm intent: the field
    -- draws a transient notice (see FieldState) instead of the refusal
    -- dying as a bare diagnostic. The intent itself is not queued.
    local session = self.session
    if session ~= nil and type(session.tick) == "number" then
      self._walkerRefusalNoticeTick = session.tick
    end
    return { ok = false, reason = reason }
  end
  local available = self._walkerAvailable
  if type(available) ~= "function" or not available() then
    return refuse("not_eligible")
  end
  local pcHost = self.pcApplicationHost
  if pcHost ~= nil and pcHost:isActive() then
    return refuse("busy")
  end
  local applicationHost = self.applicationHost
  if applicationHost ~= nil and applicationHost:isActive() then
    return refuse("busy")
  end
  -- Field stability has one authority: the session's roaming-free gate
  -- (dialogue, signpost, script menus/choices, foreground or
  -- input-owning scripts, pokegear, battle) plus an idle map transition.
  -- Roaming-free alone admits a walking player, so the settled-idle
  -- promise also requires the stationary half of the session's own
  -- start-menu gate: no committed motion and no forced movement.
  local session = self.session
  if session == nil or type(session.isRoamingFree) ~= "function" or not session:isRoamingFree() then
    return refuse("busy")
  end
  local player = session.player
  if
    type(player) ~= "table"
    or player.motion ~= "idle"
    or (type(player.isForcedMoving) == "function" and player:isForcedMoving())
  then
    return refuse("busy")
  end
  if session.transition ~= nil and session.transition.phase ~= "idle" then
    return refuse("busy")
  end
  local client = self.scripts ~= nil and self.scripts.client or nil
  if client == nil or type(client.startApplicationScript) ~= "function" then
    return refuse("busy")
  end
  local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
  local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
  local started = client:startApplicationScript(BuiltinScripts.WALKER_ENTRY_SCRIPT, session.tick + 1)
  if started == ScriptInteractionClient.RESULTS.blocked or started == nil then
    return refuse("busy")
  end
  self._walkerLaunchRefusal = nil
  self._walkerRefusalNoticeTick = nil
  return { ok = true }
end

---@return string? diagnostic of the last refused warm shortcut launch
function FieldRuntime:walkerLaunchRefusal()
  return self._walkerLaunchRefusal
end

-- How long a warm-launch refusal stays visible as a field notice.
local WALKER_REFUSAL_NOTICE_TICKS = 300

---@return { tick: integer }? the live refusal notice, or nil once it lapses
function FieldRuntime:walkerRefusalNotice()
  local noticeTick = self._walkerRefusalNoticeTick
  local session = self.session
  if noticeTick == nil or session == nil or type(session.tick) ~= "number" then
    return nil
  end
  if session.tick - noticeTick > WALKER_REFUSAL_NOTICE_TICKS then
    return nil
  end
  return { tick = noticeTick }
end

-- Records the explicit Options quit once the options modal has closed;
-- the per-tick stepper below discards the draft and takes the host Main
-- Menu save-selection route without writing a game save. Returns whether
-- the route ran: the host disposes this runtime synchronously, so the
-- caller must stop before touching the disposed field state.
function FieldRuntime:_requestTitleReturn()
  assert(self._pendingTitleReturn == nil, "one quit is pending at a time")
  self._pendingTitleReturn = true
end

-- The pending title return, admitted only once the options modal (and
-- every other application modal) has closed. The route leaves without
-- saving or applying the detached Options draft.
---@return boolean routed true when the host route ran and disposed this runtime
function FieldRuntime:_stepTitleReturn()
  if self._pendingTitleReturn ~= true then
    return false
  end
  local applicationHost = self.applicationHost
  if applicationHost ~= nil and applicationHost:isActive() then
    local status = applicationHost:status()
    if status.phase == "application" then
      return false
    end
  end
  local pcHost = self.pcApplicationHost
  if pcHost ~= nil and pcHost:isActive() then
    return false
  end
  self._pendingTitleReturn = nil
  local route = self.returnToMainMenu
  if route ~= nil then
    route()
    return true
  end
  return false
end

function FieldRuntime:failVoltorbFlipPresentation(reason)
  self:_failApplicationPresentation(reason, self.voltorbFlipScriptHost)
end

function FieldRuntime:_captureManualSaveFromMenu()
  return assert(self.saveCoordinator, "field runtime has no save coordinator"):captureManual()
end

-- The completed League ending: the published save is durable, the suspended
-- source script must never resume its own tail (the native path resets the
-- system instead), so the ending releases that environment, the ending's own
-- leases, and only then hands the host its main-menu route. The field is
-- disposed by that route's own state transition, never here. Returns whether
-- the route ran so the caller stops before touching disposed state.
---@return boolean routed true when the host route ran and disposed this runtime
function FieldRuntime:_finishLeagueEnding()
  if self._endingUi then
    self.input:clearUi()
    self._endingUi = false
  end
  local coordinator = assert(self.gameClear, "a completed ending owns its coordinator")
  local scheduler = self.session ~= nil and self.session.scriptScheduler or nil
  if scheduler ~= nil then
    local environmentId = scheduler:foregroundEnvironmentId()
    if environmentId ~= nil then
      scheduler:cancelEnvironment(environmentId, "the League ending completed")
    end
  end
  coordinator:finish()
  local presentation = self.endingPresentation
  if presentation ~= nil then
    presentation:dispose()
    self.endingPresentation = nil
  end
  local route = self.returnToMainMenu
  if route ~= nil then
    route()
    return true
  end
  return false
end

-- Composes the one authoritative dex owner before the mon service: the
-- generated catalog loads from the already-ready data scope, then Continue
-- restores the nested bucket (even when absent) with story flag 107 and
-- profile seeds while a new game starts empty. The profile National
-- compatibility value reconciles from the owner before dependent services
-- compose; valid v2 flags stay authoritative and never rewrite the story
-- flag. A failed construction or migration fails the boot instead of
-- leaving a partially composed field.
---@param loadedGame table<string, unknown>?
---@param monRoot table<string, unknown>
---@param cacheFs table<string, unknown> CacheFs-shaped
function FieldRuntime:_composePokedex(loadedGame, monRoot, cacheFs)
  local PokedexCache = require("libs.assets.src.PokedexCache")
  local PokedexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge")
  local catalog = PokedexCache.loadCatalog(cacheFs)
  self.pokedexCatalog = catalog
  local speciesRefs = {}
  for key in pairs(assert(monRoot.species, "mon catalog root carries its species")) do
    speciesRefs[key] = true
  end
  local refs = {
    species = speciesRefs,
    monCatalog = self.monCatalog,
    pokedexCatalog = catalog,
    nativeLanguage = self.monLanguage,
  }
  if loadedGame ~= nil then
    refs.legacyFlags = {
      dexEnabled = self.eventState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_GOT_POKEDEX),
      nationalDex = self.playerData.profile.nationalDex == true,
      enabledInternational = false,
      canDetectForms = false,
    }
    self.dexKnowledge = PokedexKnowledge.restore(loadedGame.pokedex, refs)
  else
    self.dexKnowledge = PokedexKnowledge.new(refs)
  end
  self.playerData.profile.nationalDex = self.dexKnowledge:hasNationalDex()
end

-- Composes the one authoritative shared word owner beside dex knowledge:
-- the immutable generated catalog loads from the already-ready data
-- scope once monLanguage exists, then Continue restores the nested
-- bucket (even when absent) while a new game starts from source
-- defaults. A failed construction or restore fails the boot instead of
-- leaving the field without its live word owner.
---@param loadedGame table<string, unknown>?
---@param cacheFs table<string, unknown> CacheFs-shaped
function FieldRuntime:_composeEasyChat(loadedGame, cacheFs)
  local EasyChatCache = require("libs.assets.src.EasyChatCache")
  local EasyChatState = require("libs.hgss.src.save.EasyChatState")
  local EasyChatCatalog = require("libs.hgss.src.ui.EasyChatCatalog")
  local catalog = EasyChatCatalog.new(EasyChatCache.loadCatalog(cacheFs))
  self.easyChatCatalog = catalog
  local language = assert(self.monLanguage, "field runtime composes word state after the mon language is known")
  if loadedGame ~= nil then
    self.easyChatState = EasyChatState.restore(loadedGame.easyChat, language, catalog)
  else
    self.easyChatState = EasyChatState.new(language, catalog)
  end
end

-- Composes the one authoritative game-stats owner beside dex knowledge:
-- Continue restores the nested bucket (even when absent, through the
-- bucket's nil->initial migration) while a new game starts empty. A
-- failed construction or migration fails the boot instead of leaving
-- the runtime without its live stats owner.
---@param loadedGame table<string, unknown>?
---@param monRoot table<string, unknown>
function FieldRuntime:_composeGameStats(loadedGame, monRoot)
  local GameStats = require("libs.hgss.src.mons.GameStats")
  local speciesRefs = {}
  for key in pairs(assert(monRoot.species, "mon catalog root carries its species")) do
    speciesRefs[key] = true
  end
  local refs = { species = speciesRefs }
  if loadedGame ~= nil then
    self.gameStats = GameStats.restore(loadedGame.gameStats, refs)
  else
    self.gameStats = GameStats.new(refs)
  end
end

-- Composes the battle-era persistent owners: roamer and encounter state,
-- restored from the loaded battle-era buckets or started fresh. Reference
-- sets come from the same mon root and world catalog the runtime boots
-- from, so selected custom content resolves exactly as validation sees it.
---@param loadedGame table<string, unknown>?
---@param monRoot table<string, unknown>
---@param world table<string, unknown>
---@param compiledEncounters table<string, unknown> the compiled encounter catalog
function FieldRuntime:_composeBattleState(loadedGame, monRoot, world, compiledEncounters)
  local HgssRoamerState = require("libs.hgss.src.encounters.HgssRoamerState")
  local speciesRefs = {}
  for key in pairs(assert(monRoot.species, "mon catalog root carries its species")) do
    speciesRefs[key] = true
  end
  local mapRefs = {}
  for mapId in pairs(assert(world.byId, "world catalog carries its map index")) do
    mapRefs[mapId] = true
  end
  local mapIdBySymbol = assert(world.bySymbol, "world catalog carries its symbol index")
  assert(
    type(compiledEncounters) == "table" and type(compiledEncounters.roamers) == "table",
    "the compiled encounter catalog carries its roamer graph"
  )
  local roamerData = compiledEncounters.roamers --[[@as table<string, unknown>]]
  local refs = { species = speciesRefs, maps = mapRefs, mapIdBySymbol = mapIdBySymbol }
  if loadedGame ~= nil and loadedGame.encounters ~= nil then
    self.roamerState = HgssRoamerState.restore(loadedGame.encounters, refs, roamerData)
  else
    self.roamerState = HgssRoamerState.new({
      records = {},
      species = speciesRefs,
      maps = mapRefs,
      native = roamerData,
      mapIdBySymbol = mapIdBySymbol,
    })
  end
  local BattleFrontierRecords = require("libs.hgss.src.save.BattleFrontierRecords")
  if loadedGame ~= nil then
    self.battleFrontierRecords = BattleFrontierRecords.restore(assert(loadedGame.battleFrontier))
  else
    self.battleFrontierRecords = BattleFrontierRecords.new()
  end
  self.battleCoordinator = FieldBattleCoordinator.new(self)
  self.pendingEncounterId = nil
  self.pendingEncounter = nil
  self.pendingWarpForm = nil
  -- The narrow battle host for script battle tasks: launch, status, and
  -- result reads delegate to the runtime's battle face. The adapter (not
  -- the whole runtime) is what scheduler services carry.
  local owner = self
  local function hostLaunch(_, spec)
    local launchId = owner:launchBattle(spec)
    -- A launch issued through the script battle host belongs to its
    -- launching task: its defeat routes to the authored continuation,
    -- never to automatic recovery. Direct and step launches keep the
    -- automatic route. The mark lands synchronously before any poll.
    owner.battleCoordinator:markScriptedLaunch(launchId)
    return launchId
  end
  local function hostStatus(_, launchId)
    return owner:battleStatus(launchId)
  end
  local function hostResult(_)
    return owner:lastBattleResult()
  end
  self._battleHost = { launchBattle = hostLaunch, battleStatus = hostStatus, lastBattleResult = hostResult }
end

-- Composes the one companion owner: durable state restored with generated
-- catalog references (or started fresh with the session seed when the
-- record predates the bucket), the live draw pair continuing the persisted
-- seeds, and the civil calendar adapter over the state checkpoint. The
-- runtime holds the state as a required owner; the draw pair and calendar
-- are transient adapters released at field shutdown. Field samples reach
-- the calendar through explicit observations, never through polling here.
-- The Mom bank: the transient savings window whose two balances are the
-- script's own view of the saved wallet and Mom's savings, and the one
-- transfer host behind the source amount screen. Both borrow the canonical
-- profile and phone state; neither stores a balance.
function FieldRuntime:_composeBank()
  local FieldSavingsBox = require("game.hgss.src.field.FieldSavingsBox")
  local BankScreenState = require("game.hgss.src.bank.BankScreenState")
  local BankTransactionHost = require("game.hgss.src.bank.BankTransactionHost")
  self.savingsBox = FieldSavingsBox.new({
    profile = self.playerData.profile,
    pokegearState = self.pokegearState,
    messages = self.messageProvider,
  })
  -- The generated keypad presentation loads on the first transfer only: a
  -- field that never talks to Mom never reads the bank family, and a cold
  -- family fails the transfer (closing the screen) instead of painting art
  -- that does not exist.
  local function measureDisplay()
    return self.presentationDisplay
  end
  local function createInterface()
    local BankCache = require("libs.assets.src.BankCache")
    local cacheFs = assert(self.cacheFs, "the bank presentation needs the version cache")
    local BankInterface = require("game.hgss.src.bank.BankInterface")
    return BankInterface.new({
      manifest = BankCache.loadManifest(cacheFs),
      measureDisplay = measureDisplay,
    })
  end
  local function createScreen(maxAmount)
    return BankScreenState.new(maxAmount)
  end
  local function clearBankUi()
    self.input:clearUi()
  end
  self.bankHost = BankTransactionHost.new({
    profile = self.playerData.profile,
    pokegearState = self.pokegearState,
    savingsBox = self.savingsBox,
    createScreen = createScreen,
    createInterface = createInterface,
    clearUi = clearBankUi,
  })
end

---@param loadedGame table<string, unknown>? the restored companion bucket's game record
---@param cacheFs table<string, unknown> the version cache reader
function FieldRuntime:_composePokegear(loadedGame, cacheFs)
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local manifest = PokegearCache.loadManifest(cacheFs)
  assert(
    type(manifest) == "table" and type(manifest.catalog) == "table",
    "companion composition needs its contact catalog"
  )
  local refs = { catalog = manifest.catalog }
  local bucket = loadedGame ~= nil and loadedGame.pokegear or nil
  -- Both draw streams seed from the RTC at every boot and are never
  -- persisted, exactly like the source InitializeMainRNG: a restored
  -- game resumes its companion state but draws fresh streams.
  local seed = self:_pokegearRtcSeed()
  if bucket ~= nil then
    assert(type(bucket) == "table", "saved companion state carries its companion record")
    self.pokegearState = PokegearState.restore(bucket, refs)
  else
    self.pokegearState = PokegearState.new({ seed = seed }, refs)
  end
  self.pokegearRandom = PokegearRandom.new(seed)
  local contacts = assert(manifest.catalog.contacts, "companion composition reads its compiled contacts")
  local momKey = nil
  for _, entry in
    ipairs(contacts --[[@as table[] ]])
  do
    local contact = entry --[[@as table<string, unknown>]]
    if contact.id == 0 then
      assert(contact.family == "mother", "native contact zero is Mom")
      assert(momKey == nil, "the compiled phonebook has one native Mom contact")
      assert(type(contact.key) == "string" and contact.key ~= "", "native Mom carries its semantic key")
      momKey = contact.key --[[@as string]]
    end
  end
  local nativeMom = assert(momKey, "the compiled phonebook has native contact zero")
  local phone = self.pokegearState:readPhone()
  assert(type(phone) == "table" and type(phone.contacts) == "table", "field composition reads phonebook state")
  if phone.contacts[nativeMom] == nil then
    self.pokegearState:registerContact(nativeMom)
  end

  local sourceSkins = assert(manifest.skins, "companion composition reads its six compiled skins")
  local unlockedSkins = {}
  for skin = 0, 5 do
    assert(sourceSkins[skin] ~= nil, "the compiled Configure palette includes every source skin")
    unlockedSkins[#unlockedSkins + 1] = skin
  end
  local preferences = self.pokegearState:readPreferences()
  assert(type(preferences) == "table", "field composition reads companion preferences")
  local savedSkins = assert(preferences.unlockedSkins, "field composition reads saved Configure skins")
  local sameSkins = #savedSkins == #unlockedSkins
  if sameSkins then
    for index, skin in ipairs(unlockedSkins) do
      if savedSkins[index] ~= skin then
        sameSkins = false
        break
      end
    end
  end
  if not sameSkins then
    self.pokegearState:setPreference("unlockedSkins", unlockedSkins)
  end
  self.pokegearCalendar = PokegearCalendar.new(self.pokegearState)
  self.pokegearManifest = manifest
  self.pokegearCatalog = manifest.catalog
end

-- Composes the one concrete companion feature over the durable owners:
-- the screen factory, script host, incoming-call owner, and radio
-- effect reader. Runs once after state, calendar, streams, clock, and
-- audio exist; script composition consumes the bundle below. A failed
-- composition releases nothing else: boot stays binary through the
-- runtime's release path.
-- Builds the shared phone greeting references from the compiled contact
-- catalog: one msg.hgss identity per native contact from that contact's
-- message bank and greeting number, plus the shared lease token. The
-- token carries the first catalogued caller's real reference: call
-- sessions freeze the identity but never display it, and per-contact text
-- resolves at call time through the message provider behind the same
-- identity language the script dialogue host already speaks. The trailing
-- number is the source greeting (phone-script) number: it resolves as a
-- direct bank entry only where the phone script table maps the selector
-- onto itself, and call-time resolution otherwise fails loudly with its
-- bank/entry evidence instead of inventing text. A contact without
-- compiled bank or greeting facts fails the boot instead of installing a
-- fabricated greeting.
---@param catalog table<string, unknown> the borrowed compiled contact catalog
---@param provider table<string, unknown> the borrowed field message provider
---@param profile table<string, unknown> the native player profile
---@param fontDef table<string, unknown> the generated field font
---@param runtime table<string, unknown> the live field runtime
---@return table<string, string> contact key to greeting reference, with .greeting as the lease token
local function phoneGreetingRefs(catalog, provider, profile, fontDef, runtime)
  local Errors = require("libs.errors.src.Errors")
  local ScriptErrors = require("libs.script.src.errors")
  local contacts = assert(catalog.contacts, "companion feature needs its compiled contacts")
  assert(type(contacts) == "table", "companion greeting references read the compiled contacts")
  assert(type(provider) == "table", "phone text resolves through the field message provider")
  assert(type(profile) == "table" and type(profile.name) == "string", "phone text reads the live player profile")
  assert(type(fontDef) == "table", "phone text uses the generated field font")
  assert(type(runtime) == "table", "phone substitutions read the live field runtime")
  local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
  local phoneLabels = assert(catalog.landmarkLabels, "phone catalog carries landmark message references")
  local messages = {}
  local contactsByKey = {}
  local firstRef = nil
  -- The caller landmark section the phone catalog compiled from the
  -- contact map's header (MapHeader_GetMapSec behind slot 3).
  ---@param contact table<string, unknown> compiled contact record
  ---@return integer map section
  local function contactMapSection(contact)
    local section = contact.mapSectionNativeId
    assert(type(section) == "number" and section % 1 == 0, "caller landmarks read the contact's native map section")
    return section
  end
  for _, record in
    ipairs(contacts --[[@as table<integer, unknown>]])
  do
    local contact = record --[[@as table<string, unknown>]]
    local key = contact.key
    local bank = contact.messageBank
    local entry = contact.phoneScriptIfLocal
    assert(type(key) == "string" and key ~= "", "companion greeting references name their contact")
    assert(
      type(bank) == "number" and bank % 1 == 0 and bank >= 0,
      "companion greeting references read the compiled message bank for " .. key
    )
    assert(
      type(entry) == "number" and entry % 1 == 0 and entry >= 0,
      "companion greeting references read the compiled greeting number for " .. key
    )
    contactsByKey[
      key --[[@as string]]
    ] = contact
    local ref = string.format("msg.hgss.%d.%d", bank, entry)
    messages[
      key --[[@as string]]
    ] = ref
    if firstRef == nil then
      firstRef = ref
    end
  end
  assert(firstRef ~= nil, "companion greeting references need at least one compiled contact")
  messages.greeting = firstRef
  -- Per-call substitution staging behind generic and word scripts:
  -- the conversation engine draws the chatter species pair and the
  -- word pick before the text prints, and the resolvers below read
  -- them back by caller. One foreground call owns the lease, so one
  -- staged entry at a time is exact.
  messages.speciesStaging = {}
  messages.wordStaging = {}
  ---@param contactKey string
  ---@param resolveMessage fun(bankId: integer, messageId: integer, contactKey: string): table<string, unknown>
  ---@return string word display text
  local function wordTextFor(contactKey, resolveMessage)
    local staging = assert(messages.wordStaging, "word scripts stage their pick before the text prints")
    local stored = (staging --[[@as table<string, unknown>]])[contactKey]
    assert(type(stored) == "table", "word scripts stage their pick for the caller")
    local record = stored --[[@as table<string, unknown>]]
    local base, pick = record.base, record.pick
    assert(type(base) == "string" and type(pick) == "number", "word picks carry their bank reference and draw")
    local PhoneGreetingSets = require("game.hgss.src.pokegear.PhoneGreetingSets")
    local bank, entry = PhoneGreetingSets.wordEntry(base --[[@as string]], pick --[[@as integer]])
    return resolveMessage(bank, entry, contactKey).text
  end
  ---@param contactKey string
  ---@param which string "a" for the party mon, "b" for the encounter mon
  ---@return string species display name
  local function speciesNameFor(contactKey, which)
    local staging = assert(messages.speciesStaging, "generic chatter stages its species pair before the text prints")
    local pair = (staging --[[@as table<string, unknown>]])[contactKey]
    assert(type(pair) == "table", "generic chatter stages species for its caller")
    local key = (pair --[[@as table<string, unknown>]])[which]
    assert(type(key) == "string" and key ~= "", "generic chatter stages species keys")
    local monCatalog = assert(runtime.monCatalog, "species names resolve through the domain mon catalog")
    local species = monCatalog:species(key --[[@as string]])
    assert(type(species) == "table" and type(species.name) == "string", "species keys resolve names")
    return species.name --[[@as string]]
  end
  local function resolve(bankId, messageId, contactKey)
    local acquire = provider.acquireBank --[[@as fun(self: table<string, unknown>, bankId: integer): table<string, unknown>? , Errors.Error?]]
    local release = provider.releaseBank --[[@as fun(self: table<string, unknown>, bankId: integer)]]
    local get = provider.get --[[@as fun(self: table<string, unknown>, bankId: integer, messageId: integer): table<string, unknown>? , Errors.Error?]]
    local format = provider.format --[[@as fun(self: table<string, unknown>, template: table<string, unknown>, context: table<string, unknown>, resolvers: table<integer, function>): table<string, unknown>]]
    assert(
      type(acquire) == "function"
        and type(release) == "function"
        and type(get) == "function"
        and type(format) == "function"
    )
    local bank, acquireError = acquire(provider, bankId)
    assert(type(bank) == "table", "phone text bank " .. bankId .. " is acquired: " .. tostring(acquireError))
    local function formatMessage()
      local template, getError = get(provider, bankId, messageId)
      assert(
        type(template) == "table",
        "phone message " .. bankId .. "." .. messageId .. " exists: " .. tostring(getError)
      )
      local resolvers = {}
      local templateTokens = (template --[[@as table<string, unknown>]]).tokens
      assert(type(templateTokens) == "table", "phone templates carry tokens")
      for _, token in ipairs(templateTokens) do
        if token.kind == "substitution" and token.control == FieldMessageText.TRNAME then
          local function resolveTrainerName()
            return assert(FieldMessageProvider.asciiGlyphTokens(profile.name, fontDef))
          end
          resolvers[token.control] = resolveTrainerName
        elseif
          token.kind == "substitution"
          and token.control >= FieldMessageText.STRVAR_1
          and token.control < FieldMessageText.STRVAR_1 + 0x100
        then
          assert(type(contactKey) == "string", "phone substitutions identify their caller")
          -- The buffer slot is the marker's first argument, never the
          -- control low byte: the retail encoder folds that argument's
          -- predecessor into the command (msgenc MessagesEncoder), while
          -- expansion indexes the buffered fields by the first argument
          -- (message_format StringExpandPlaceholders via
          -- MsgArray_ControlCodeGetField(cstr, 0)). PhoneCall buffers the
          -- player name at 0, the caller name at 1, and the player and
          -- caller landmarks at 2 and 3
          -- (PhoneCall_InitMsgDataAndBufferNames), so {STRVAR_1 3, 0, 0}
          -- names the player behind slot zero. One resolver per control
          -- dispatches on its call-time arguments, so markers sharing a
          -- control but naming different slots each resolve.
          local function resolveSourceSubstitution(_, args, _)
            local slot = type(args) == "table" and args[1] or nil
            local text = nil
            if slot == 0 then
              text = profile.name
            elseif slot == 1 then
              local contact = assert(contactsByKey[contactKey], "caller-name substitution resolves a catalog contact")
              text = resolve(contact.messageBank, 0).text
            elseif slot == 4 then
              -- Word-kind scripts buffer the drawn bank entry at slot 4
              -- (BufferString slot 4 behind WORD side effects).
              text = wordTextFor(contactKey, resolve)
            elseif slot == 10 then
              -- Slot 10 is the Mom balance behind dynamic Mother entries
              -- and the caller-party species behind generic chatter.
              -- Static lines never address it for Mother, so the static
              -- path carries no balance and keeps the historical zero.
              local contact = assert(contactsByKey[contactKey], "slot-ten substitution resolves a catalog contact")
              if contact.family == "mother" then
                text = "0"
              else
                text = speciesNameFor(contactKey, "a")
              end
            elseif slot == 11 then
              -- Slot 11 is the map encounter species behind generic
              -- chatter (BufferSpeciesName slot 11).
              text = speciesNameFor(contactKey, "b")
            elseif slot == 2 or slot == 3 then
              local mapSection = nil
              if slot == 2 then
                local session = runtime.session
                local currentMap = type(session) == "table" and session.currentMap or runtime.runtimeMap
                assert(type(currentMap) == "table", "player landmark substitution reads the current map")
                mapSection = currentMap.mapSectionNativeId
              else
                local contact =
                  assert(contactsByKey[contactKey], "caller landmark substitution resolves a catalog contact")
                mapSection = contactMapSection(contact)
              end
              assert(
                type(mapSection) == "number" and mapSection % 1 == 0,
                "landmark substitutions use native map sections"
              )
              local landmarkBankId, landmarkEntryId = phoneLabels.bank, mapSection
              local acquireLandmark = provider.acquireBank --[[@as fun(self: table<string, unknown>, bankId: integer): table<string, unknown>? , Errors.Error?]]
              local releaseLandmark = provider.releaseBank --[[@as fun(self: table<string, unknown>, bankId: integer)]]
              local landmarkBank =
                assert(acquireLandmark(provider, landmarkBankId), "the native landmark bank is available")
              local landmarkCount = landmarkBank.messageCount --[[@as integer]]
              releaseLandmark(provider, landmarkBankId)
              if landmarkEntryId == 0 or landmarkEntryId >= landmarkCount then
                landmarkBankId, landmarkEntryId = phoneLabels.fallbackBank, phoneLabels.fallbackEntry
              end
              text = resolve(landmarkBankId, landmarkEntryId, contactKey).text
            end
            if text == nil then
              return nil
            end
            return assert(FieldMessageProvider.asciiGlyphTokens(text, fontDef))
          end
          resolvers[token.control] = resolveSourceSubstitution
        end
      end
      return format(provider, template, {}, resolvers)
    end
    local ok, result = pcall(formatMessage)
    release(provider, bankId)
    if not ok then
      error(result, 0)
    end
    assert(
      not result.hadUnresolvedSubstitutions,
      "phone message substitutions resolve through the field profile: " .. result.text
    )
    return result
  end
  ---@param _ table<string, unknown>
  ---@param contactKey string
  ---@return string resolved caller name
  local function resolveName(_, contactKey)
    local contact = assert(contactsByKey[contactKey], "phone name resolves a catalog contact")
    local name = assert(contact.name, "phone contact carries its source name reference")
    local formatted = resolve(name.bank, name.entry, contactKey)
    return formatted.text
  end
  messages.resolveName = resolveName
  ---@param _ table<string, unknown>
  ---@param contactKey string
  ---@return string resolved class name
  local function resolveClass(_, contactKey)
    local contact = assert(contactsByKey[contactKey], "phone class resolves a catalog contact")
    local class = assert(contact.class, "phone contact carries its source class rule")
    if class.kind == "blank" then
      return ""
    end
    return resolve(class.bank, class.entry, contactKey).text
  end
  messages.resolveClass = resolveClass
  ---@param _ table<string, unknown>
  ---@param contactKey string
  ---@param scriptId integer native script index
  ---@param entryOffset integer? generic2 entry offset inside the definition run
  ---@return table<string, unknown> formatted message text
  local function resolveLine(_, contactKey, scriptId, entryOffset)
    local contact = assert(contactsByKey[contactKey], "phone dialogue resolves a catalog contact")
    local definitions = catalog.callDefinitions
    assert(type(definitions) == "table", "phone dialogue reads the compiled native script table")
    local definition = assert(definitions[scriptId], "phone dialogue uses a compiled native script")
    local gender = profile.gender == 0 and "male" or profile.gender == 1 and "female" or nil
    assert(gender ~= nil, "phone dialogue has a native player gender")
    local message = definition[gender]
    if type(message) ~= "table" or message.bank ~= contact.messageBank then
      local failure = Errors.new(
        ScriptErrors.FEATURE_UNAVAILABLE,
        "native phone script belongs to a different caller bank",
        { contact = contactKey, script = scriptId, bank = contact.messageBank }
      )
      error({ code = failure.code, message = failure.message, context = failure.context, domain = "phone" })
    end
    return resolve(message.bank, message.entry + (entryOffset or 0), contactKey)
  end
  messages.resolveLine = resolveLine
  -- The source time-of-day greeting behind static calls: bank 640
  -- indexed by the contact greeting set, the call time band, the
  -- direction, and the player gender, exactly like
  -- PhoneCall_PrintGreeting over sGreetingMsgIDs. A 0xFF set or an
  -- unknown contact skips the greeting with nil instead of text.
  ---@param _ table<string, unknown>
  ---@param contactKey string
  ---@param timeOfDay integer 0 morning, 1 day, 2 night
  ---@param isIncoming boolean
  ---@return table<string, unknown>? formatted greeting text, nil when the caller skips it
  local function resolveCallGreeting(_, contactKey, timeOfDay, isIncoming)
    local contact = contactsByKey[contactKey]
    if type(contact) ~= "table" then
      return nil
    end
    local set = (contact --[[@as table<string, unknown>]]).greetingMsgSet
    if type(set) ~= "number" or set == 255 then
      return nil
    end
    assert(timeOfDay == 0 or timeOfDay == 1 or timeOfDay == 2, "call greetings read the call time band")
    local gender = profile.gender == 0 and 0 or profile.gender == 1 and 1 or nil
    assert(gender ~= nil, "call greetings have a native player gender")
    local GreetingSets = require("game.hgss.src.pokegear.PhoneGreetingSets")
    local entry = GreetingSets.entry(set, timeOfDay, isIncoming == true, gender)
    assert(type(entry) == "number", "call greetings resolve a bank 640 entry")
    return resolve(640, entry, contactKey)
  end
  messages.resolveCallGreeting = resolveCallGreeting
  -- Direct bank-entry reader behind the dynamic Mother flow: intro
  -- 664.(7+param), prompt 22/23/24/27/28, gift-full 21, result 25/26.
  -- Entries resolve through the caller's own bank with the same player
  -- and landmark substitutions as static lines, plus the Mom balance
  -- integer slot (BufferIntegerAsString slot 10) when the caller passes
  -- it. Retail fallback identical: caller-landmark id 0 → bank 280
  -- entry 2 ("Faraway place").
  ---@param _ table<string, unknown>
  ---@param contactKey string
  ---@param entry integer bank entry number
  ---@param opts table<string, unknown>? { balance: integer? }
  ---@return table<string, unknown> formatted message text
  local function resolveContactEntry(_, contactKey, entry, opts)
    local contact = assert(contactsByKey[contactKey], "phone entry resolves a catalog contact")
    assert(type(entry) == "number" and entry % 1 == 0, "phone entries name their bank entry")
    local balance = type(opts) == "table" and opts.balance or nil
    if balance ~= nil then
      assert(type(balance) == "number" and balance % 1 == 0, "phone balance formats its integer slot")
    end
    -- Dynamic Bill stages the active box name and free count for the
    -- slot-10/11 substitutions behind GearPhoneCall_Bill case 2
    -- (BufferString slot 10, BufferIntegerAsString slot 11).
    local boxName = type(opts) == "table" and opts.boxName or nil
    if boxName ~= nil then
      assert(type(boxName) == "string" and boxName ~= "", "phone box names format their string slot")
    end
    local freeCount = type(opts) == "table" and opts.freeCount or nil
    if freeCount ~= nil then
      assert(type(freeCount) == "number" and freeCount % 1 == 0, "phone box counts format their integer slot")
    end
    -- Dynamic Kurt stages the ball item and handed quantity for the
    -- slot-10/11 substitutions behind GearPhoneCall_Kurt case 1
    -- (BufferItemName slot 10, BufferIntegerAsString slot 11).
    local ballItem = type(opts) == "table" and opts.ballItem or nil
    if ballItem ~= nil then
      assert(type(ballItem) == "string" and ballItem ~= "", "phone ball items format their string slot")
    end
    local kurtCount = type(opts) == "table" and opts.kurtCount or nil
    if kurtCount ~= nil then
      assert(type(kurtCount) == "number" and kurtCount % 1 == 0, "phone kurt counts format their integer slot")
    end
    -- Dynamic Day Care Man stages both stabled nicknames for slots
    -- 10/11 behind the whole call, exactly like the selection-time
    -- buffers; the Lady re-buffers one nickname and growth per
    -- growth report instead.
    local nickA = type(opts) == "table" and opts.nickA or nil
    if nickA ~= nil then
      assert(type(nickA) == "string" and nickA ~= "", "phone nicknames format their string slot")
    end
    local nickB = type(opts) == "table" and opts.nickB or nil
    if nickB ~= nil then
      assert(type(nickB) == "string" and nickB ~= "", "phone nicknames format their string slot")
    end
    local nickname = type(opts) == "table" and opts.nickname or nil
    if nickname ~= nil then
      assert(type(nickname) == "string" and nickname ~= "", "phone nicknames format their string slot")
    end
    local growth = type(opts) == "table" and opts.growth or nil
    if growth ~= nil then
      assert(type(growth) == "number" and growth % 1 == 0, "phone growth formats its integer slot")
    end
    -- Dynamic Oak stages the seen and owned counts for slots 5/6
    -- behind the evaluation message, like BufferIntegerAsString in
    -- GearPhoneCall_ProfOak case 3.
    local seenCount = type(opts) == "table" and opts.seenCount or nil
    if seenCount ~= nil then
      assert(type(seenCount) == "number" and seenCount % 1 == 0, "phone dex counts format their integer slot")
    end
    local ownedCount = type(opts) == "table" and opts.ownedCount or nil
    if ownedCount ~= nil then
      assert(type(ownedCount) == "number" and ownedCount % 1 == 0, "phone dex counts format their integer slot")
    end
    local areaNames = type(opts) == "table" and opts.areaNames or nil
    if areaNames ~= nil then
      assert(type(areaNames) == "table", "phone area names stage their string slots")
    end
    local bankId, messageId = contact.messageBank, entry
    local acquire = provider.acquireBank
    local release = provider.releaseBank
    local get = provider.get
    local format = provider.format
    assert(acquire(provider, bankId), "phone entry bank is available")
    local function formatEntry()
      local template = assert(get(provider, bankId, messageId), "phone entry exists")
      local resolvers = {}
      local templateTokens = (template --[[@as table<string, unknown>]]).tokens
      assert(type(templateTokens) == "table", "phone templates carry tokens")
      for _, token in ipairs(templateTokens) do
        if token.kind == "substitution" and token.control == FieldMessageText.TRNAME then
          local function resolveTrainerName()
            return assert(FieldMessageProvider.asciiGlyphTokens(profile.name, fontDef))
          end
          resolvers[token.control] = resolveTrainerName
        elseif
          token.kind == "substitution"
          and token.control >= FieldMessageText.STRVAR_1
          and token.control < FieldMessageText.STRVAR_1 + 0x100
        then
          -- The buffer slot is the marker's first argument, never the
          -- control low byte (see the static path above for the source
          -- rule). Mother buffers her savings balance at field 10
          -- (BufferIntegerAsString in phone_scripts_mother), so
          -- {STRVAR_1 55, 10, 0} reads the balance behind slot ten.
          local function resolveSourceSubstitution(_, args, _)
            local slot = type(args) == "table" and args[1] or nil
            local text = nil
            if slot == 0 then
              text = profile.name
            elseif slot == 1 then
              local contactRecord = assert(contactsByKey[contactKey])
              text = resolve(contactRecord.messageBank, 0, contactKey).text
            elseif slot == 5 then
              -- Slot 5 is the seen count behind dynamic Oak
              -- evaluations; other families leave it unresolved so
              -- the provider reports the missing substitution.
              if contact.family == "oak" and seenCount ~= nil then
                text = tostring(seenCount)
              end
            elseif slot == 6 then
              -- Slot 6 is the owned count behind dynamic Oak
              -- evaluations.
              if contact.family == "oak" and ownedCount ~= nil then
                text = tostring(ownedCount)
              end
            elseif slot == 2 or slot == 3 then
              local mapSection = nil
              if slot == 2 then
                local session = runtime.session
                local currentMap = type(session) == "table" and session.currentMap or runtime.runtimeMap
                assert(type(currentMap) == "table", "player landmark substitution reads the current map")
                mapSection = currentMap.mapSectionNativeId
              else
                local contactRecord = assert(contactsByKey[contactKey])
                mapSection = contactMapSection(contactRecord)
              end
              local landmarkBankId, landmarkEntryId = phoneLabels.bank, mapSection
              local landmarkBank = assert(provider.acquireBank(phoneLabels.bank))
              local landmarkCount = landmarkBank.messageCount
              provider.releaseBank(phoneLabels.bank)
              if landmarkEntryId == 0 or landmarkEntryId >= landmarkCount then
                landmarkBankId, landmarkEntryId = phoneLabels.fallbackBank, phoneLabels.fallbackEntry
              end
              text = resolve(landmarkBankId, landmarkEntryId, contactKey).text
            elseif slot == 10 or slot == 12 or slot == 13 or slot == 14 then
              if contact.family == "bill" and boxName ~= nil then
                text = boxName
              elseif contact.family == "kurt" and ballItem ~= nil then
                local item = assert(runtime.itemCatalog, "phone ball names resolve through the item catalog")
                local definition = item:item(ballItem --[[@as string]])
                assert(
                  type(definition) == "table" and type((definition --[[@as table<string, unknown>]]).name) == "string",
                  "phone ball items resolve display names"
                )
                text = (definition --[[@as table<string, unknown>]]).name --[[@as string]]
              elseif contact.family == "daycare" and nickA ~= nil then
                text = nickA
              elseif contact.family == "daycare" and nickname ~= nil then
                text = nickname
              elseif contact.family == "baoba" and areaNames ~= nil then
                text = areaNames[slot - 9]
              else
                text = tostring(balance or 0)
              end
            elseif slot == 11 then
              -- Slot 11 is the free box count behind dynamic Bill
              -- status lines, the handed quantity behind Kurt, the
              -- second nickname behind the Day Care Man pair report,
              -- the growth behind Lady reports, and the second area
              -- name behind Baoba; other families leave it unresolved
              -- so the provider reports the missing substitution.
              if contact.family == "bill" and freeCount ~= nil then
                text = tostring(freeCount)
              elseif contact.family == "kurt" and kurtCount ~= nil then
                text = tostring(kurtCount)
              elseif contact.family == "daycare" and nickB ~= nil then
                text = nickB
              elseif contact.family == "daycare" and growth ~= nil then
                text = tostring(growth)
              elseif contact.family == "baoba" and areaNames ~= nil then
                text = areaNames[2]
              end
            end
            if text == nil then
              return nil
            end
            return assert(FieldMessageProvider.asciiGlyphTokens(text, fontDef))
          end
          resolvers[token.control] = resolveSourceSubstitution
        end
      end
      return format(provider, template, {}, resolvers)
    end
    local ok, result = pcall(formatEntry)
    release(provider, bankId)
    if not ok then
      error(result, 0)
    end
    assert(not result.hadUnresolvedSubstitutions, "phone entry substitutions resolve through the field profile")
    return result
  end
  messages.resolveContactEntry = resolveContactEntry
  -- The narrow bank271 UI text reader behind live calls: choice labels,
  -- the choice tooltip, and the three hangup messages. Both the menu
  -- card and direct scripted calls share this facade, so both resolve
  -- through the same provider acquire/format/release round trip. Only
  -- the entries the call UI actually reads are admitted; anything else
  -- is a programming error, never a default label.
  ---@param _ table<string, unknown>
  ---@param entryId integer bank271 entry number
  ---@return table<string, unknown> formatted message text
  local function resolvePhoneUiMessage(_, entryId)
    local known = type(entryId) == "number"
      and entryId % 1 == 0
      and ((entryId >= 8 and entryId <= 19) or entryId == 22 or (entryId >= 30 and entryId <= 35) or entryId == 37)
    if not known then
      local failure = Errors.new(
        ScriptErrors.FEATURE_UNAVAILABLE,
        "phone UI text names a known bank271 entry, got " .. tostring(entryId),
        { entry = entryId }
      )
      error({ code = failure.code, message = failure.message, context = failure.context, domain = "phone" })
    end
    return resolve(271, entryId)
  end
  messages.resolvePhoneUiMessage = resolvePhoneUiMessage
  return messages
end

---@param boot table<string, unknown>
function FieldRuntime:_composePokegearFeature(boot)
  local PokegearComposition = require("game.hgss.src.pokegear.PokegearComposition")
  local manifest = assert(self.pokegearManifest, "companion feature needs its compiled manifest")
  local catalog = assert(self.pokegearCatalog, "companion feature needs its contact catalog")
  local bundle = PokegearComposition.compose(self, {
    state = assert(self.pokegearState, "companion feature needs its durable state"),
    catalog = catalog,
    assets = manifest,
    clock = assert(self.localClock, "companion feature needs its civil clock"),
    audio = self.audio or boot.audioService,
    messages = phoneGreetingRefs(catalog, self.messageProvider, self.playerData.profile, self.fontDef, self),
  })
  self.pokegear = bundle
  self.pokegearApplications = assert(bundle.scriptHost, "companion feature carries its script host")
  self.incomingCalls = assert(bundle.incoming, "companion feature carries its incoming owner")
end

-- One compiled phone-trigger key by its source slot: slot 5 is the Day-Care
-- call the committed-step check raises when it produces an egg, and slot 0 the
-- call the hatched original gift raises.
---@param slot integer
---@return table<string, unknown>
function FieldRuntime:_pokegearTrigger(slot)
  local catalog = assert(self.pokegearCatalog, "the Day Care needs the companion trigger catalog")
  for _, trigger in ipairs(assert(catalog.callTriggers, "the companion catalog carries its call triggers")) do
    if trigger.slot == slot then
      return trigger
    end
  end
  error("the companion catalog carries phone trigger " .. tostring(slot), 0)
end

---@param slot integer
---@return string
function FieldRuntime:_pokegearTriggerKey(slot)
  local key = self:_pokegearTrigger(slot).key
  assert(type(key) == "string" and key ~= "", "phone trigger " .. tostring(slot) .. " carries its key")
  return key
end

-- The contact a compiled phone trigger rings as (slot 5: the Day-Care Man).
---@param slot integer
---@return string
function FieldRuntime:_pokegearTriggerContact(slot)
  local contact = self:_pokegearTrigger(slot).contact
  assert(type(contact) == "string" and contact ~= "", "phone trigger " .. tostring(slot) .. " names its caller")
  return contact
end

-- The companion seed: the source RngSeedFromRTC packing of the
-- current civil moment plus the boot frame counter (gf_rtc.h):
--   year + month*0x100*day*0x10000 + hour*0x10000
--     + (minute + second) * 0x1000000 + vblankCounter   (mod 2^32)
-- with the year since 2000. The host frame counter stands in for
-- gSystem.vblankCounter; os.clock is the process elapsed time.
---@return integer
function FieldRuntime:_pokegearRtcSeed()
  local clock = assert(self.localClock, "companion seeding reads the host clock")
  local sample = clock:nowLocal()
  local vblank = math.floor(os.clock() * 60) % 4294967296
  local seed = (sample.year - 2000)
    + sample.month * 0x100 * sample.day * 0x10000
    + sample.hour * 0x10000
    + (sample.minute + sample.second) * 0x1000000
    + vblank
  return math.floor(seed % 4294967296)
end

-- Attaches the presentation port used by field-owned battles.
---@param port table<string, unknown>
function FieldRuntime:attachBattlePresentation(port)
  self.battleCoordinator:attachBattlePresentation(port)
end

-- Builds the detached scenario for one launch request from the prepared
-- encounter (consuming a matching pending preparation exactly once), the
-- resolved trainer party, or an explicit staged scenario. Native trainer
-- identities resolve through the composed trainer catalog and materializer
-- before shaping; explicit caller-authored parties still ride through
-- untouched, and unknown trainer identities fail loudly.
--
-- The follower's party slot rides the scenario when one walks behind the
-- player (BattleSystem_GetFollowMonSlot): send-outs onto that slot skip
-- their ball throw, matching Task_FollowMonSlideIn/SendOut. No follower
-- out leaves the field absent, matching the native 0xFF default.
---@param request table<string, unknown>
---@return table<string, unknown> detached scenario fragment
function FieldRuntime:buildBattleScenario(request)
  assert(type(request) == "table" and type(request.kind) == "string", "scenario builds need their request")
  local scenario = self:_buildBattleScenarioFragment(request)
  local followMonSlot = self:_launchFollowMonSlot()
  -- The launch map section rides the scenario for location-gated battle
  -- mechanics (friendship bonuses resolve the battle map section
  -- mid-battle). Maps without a native section stamp nothing: older
  -- hand-built scenarios keep their historical behavior.
  local currentMap = self.session and self.session.currentMap or self.runtimeMap
  local section = type(currentMap) == "table" and currentMap.mapSectionNativeId or nil
  if type(section) == "number" and section % 1 == 0 and section >= 0 then
    scenario.location = section
  end
  local payload = request.payload
  local selector = type(payload) == "table" and (payload --[[@as table<string, unknown>]]).followSlot or nil
  if
    type(selector) == "number"
    and selector ~= 0
    and (payload --[[@as table<string, unknown>]]).partner == nil
  then
    -- src/encounter.c::SetupAndStartTrainerBattle: a deliberate send-out
    -- selector names the follower's own party slot for the position the
    -- battle type selects (the single player position). A multi battle names
    -- the ally position instead, which never shares the player's roster here,
    -- so only the single-opponent branch rewrites the player's own send-out.
    followMonSlot = 0
  end
  if type(followMonSlot) == "number" then
    scenario.followMonSlot = followMonSlot
  end
  return scenario
end

---@param request table<string, unknown> admitted source battle request
---@return table<string, unknown> detached scenario fragment without field send-out facts
function FieldRuntime:_buildBattleScenarioFragment(request)
  local HgssBattleScenarioFactory = require("libs.hgss.src.battle.HgssBattleScenarioFactory")
  local live = { party = self.monService, bag = self.bagService, world = self.scripts.worldState }
  -- The current player reward identity rides the scenario context for
  -- traded and foreign award classification: the validated profile owns
  -- the trainer facts and the composed mon language owns the language key.
  if self.playerData ~= nil and self.playerData.profile ~= nil and self.monLanguage ~= nil then
    local profile = self.playerData.profile --[[@as table<string, unknown>]]
    if type(profile.trainerId) == "number" and type(profile.name) == "string" then
      local playerClassKey = ({ [0] = "PKMN_TRAINER_ETHAN", [1] = "PKMN_TRAINER_LYRA" })[profile.gender]
      assert(type(playerClassKey) == "string", "the validated player profile selects Ethan or Lyra")
      live.player = {
        trainerId = profile.trainerId,
        trainerName = profile.name,
        trainerGender = profile.gender,
        badges = profile.badges,
        language = self.monLanguage,
        trainerClassKey = playerClassKey,
        metBill = self.eventState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_SYS_MET_BILL),
      }
    end
  end
  if request.kind == "wild" then
    local payload = request.payload
    assert(type(payload) == "table", "wild launches carry their payload")
    if self.pendingEncounter ~= nil then
      local pending = self.pendingEncounter --[[@as table<string, unknown>]]
      if payload.attemptId == nil or payload.attemptId == pending.id then
        local encounter = self:consumePendingEncounter()
        local mons = encounter.mons --[[@as table<integer, unknown>]]
        assert(type(mons) == "table" and type(mons[1]) == "table", "prepared encounters carry their mon")
        local first = mons[1] --[[@as table<string, unknown>]]
        assert(type(first.mon) == "table", "prepared encounters carry their mon record")
        local environment = {}
        for key, value in pairs(encounter.environment) do
          environment[key] = value
        end
        -- The Repeat Ball reads the wild species' Pokedex caught flag.
        local species = first.mon.species --[[@as string]]
        local dex = assert(self.dexKnowledge, "wild launches read the Pokedex caught flags")
        environment.caughtSpecies = dex:isCaught(species) and { [species] = true } or {}
        return HgssBattleScenarioFactory.fromEncounter({
          attemptId = encounter.id,
          mon = first.mon,
          format = encounter.format,
          environment = environment,
        }, live)
      end
    end
    -- A bare species/level foe never passed preparation, so the kernel
    -- would read unwritten combat facts for it: materialize it once here
    -- through the existing wild factory on the world stream (the trainer
    -- materialization precedent), exactly like a scripted static
    -- encounter. Prepared encounters already carry full records and skip
    -- this; without the composed catalogs the descriptor rides through
    -- untouched and fails loudly only if it ever settles, as before.
    if type(payload.species) == "string" or type(payload.species) == "number" then
      local grown = self:_materializeDescriptorFoe(payload --[[@as table<string, unknown>]])
      if grown ~= nil then
        local staged = {}
        for key, value in pairs(payload) do
          staged[key] = value
        end
        staged.mon = grown
        -- The Repeat Ball reads the wild species' Pokedex caught flag,
        -- exactly like a prepared encounter launch. Compositions without
        -- the dex owner (headless tools) stamp no flag, like the battle
        -- runtime's own dex tolerance.
        local dex = self.dexKnowledge
        if dex ~= nil then
          local species = grown.species --[[@as string]]
          local environment = {}
          if type(payload.environment) == "table" then
            for key, value in
              pairs(payload.environment --[[@as table<string, unknown>]])
            do
              environment[key] = value
            end
          end
          environment.caughtSpecies = dex:isCaught(species) and { [species] = true } or {}
          staged.environment = environment
        end
        payload = staged
      end
    end
    return HgssBattleScenarioFactory.fromEncounter(payload --[[@as table<string, unknown>]], live)
  end
  if request.kind == "trainer" then
    return HgssBattleScenarioFactory.fromTrainer(
      self:_trainerPayload(request.payload --[[@as table<string, unknown>]]),
      live
    )
  end
  -- Retail catching-tutorial (scrcmd_c.c ScrCmd_CatchingTutorial opcode
  -- 251 via BattleSetup_New_Tutorial): the lesson runs its fixed Marill
  -- and Rattata content with 20× balls behind the tutorial marker,
  -- never live party or bag state. Map-script content owns the trigger;
  -- a test-only launch without the script still builds the same lesson
  -- through this seam.
  if request.kind == "tutorial" then
    local payload = request.payload
    assert(type(payload) == "table", "tutorial launches carry their payload")
    local lesson = HgssBattleScenarioFactory.TUTORIAL_LESSON
    return HgssBattleScenarioFactory.fromTutorial({
      attemptId = payload.attemptId,
      mons = { player = self:_materializeLessonMon(lesson.player), foe = self:_materializeLessonMon(lesson.foe) },
    }, live)
  end
  return HgssBattleScenarioFactory.fromScript(request.payload --[[@as table<string, unknown>]], live)
end

---@return table<string, unknown> the consumed prepared encounter
function FieldRuntime:consumePendingEncounter()
  local pending = assert(self.pendingEncounter, "no prepared encounter to consume")
  local id = self.pendingEncounterId
  self.pendingEncounter = nil
  self.pendingEncounterId = nil
  if self._encounters ~= nil and id ~= nil then
    return self._encounters:consume(id)
  end
  return pending
end

-- The field-owned origin facts behind a wild creation: the active map's
-- native section identity and the host clock's civil date, copied once at
-- admission. Terrain stays neutral until a sourced numeric mapping exists.
-- Missing section or clock facts fail loudly instead of guessing.
---@return { location: integer, date: { year: integer, month: integer, day: integer }, terrain: integer }
function FieldRuntime:_wildMetContext()
  local session = self.session
  local currentMap = session ~= nil and session.currentMap or self.runtimeMap
  local nativeId = currentMap ~= nil and currentMap.mapSectionNativeId or nil
  assert(
    type(nativeId) == "number" and nativeId % 1 == 0 and nativeId >= 0 and nativeId <= 0xFFFF,
    "wild encounters require the active native map section"
  )
  local clock = assert(self.localClock, "wild encounters require their host clock")
  local now = clock:nowLocal()
  assert(type(now) == "table", "wild encounters read their host clock date")
  assert(
    type(now.year) == "number"
      and now.year % 1 == 0
      and now.year >= 2000
      and now.year <= 2255
      and type(now.month) == "number"
      and now.month % 1 == 0
      and now.month >= 1
      and now.month <= 12
      and type(now.day) == "number"
      and now.day % 1 == 0
      and now.day >= 1
      and now.day <= 31,
    "wild encounters require a valid host clock date"
  )
  return {
    location = nativeId,
    date = { year = now.year, month = now.month, day = now.day },
    terrain = 0,
  }
end

-- The field Pokémon picture window behind Screen 452/453: one borrowed
-- generated portrait family, the mon catalog that resolves a source species
-- number, and the one dex owner that records the shown species as seen.
---@param cacheFs CacheFs
function FieldRuntime:_composeMonPictureWindow(cacheFs)
  local MonAssetSchema = require("libs.assets.src.MonAssetSchema")
  local FieldMonPictureWindow = require("game.hgss.src.field.FieldMonPictureWindow")
  local portraits = assert(
    cacheFs:loadLua(MonCache.portraitManifestPath()),
    "the field picture window requires the generated portrait manifest"
  )
  assert(MonAssetSchema.isValidPortraitManifest(portraits), "the portrait manifest satisfies its current schema")
  local catalog = assert(self.monCatalog, "the picture window resolves source species through the mon catalog")
  assert(self.dexKnowledge, "the picture window publishes sightings through the dex owner")
  local mons = assert(self.monService, "the picture window stages synthetic sightings through the mon service")
  local function markSeen(species)
    return mons:markSpeciesSeen(species) == true
  end
  local function speciesKeyByNativeId(nativeId)
    return catalog:speciesKeyByNativeId(nativeId)
  end
  self.monPicture = FieldMonPictureWindow.new({
    portraits = portraits,
    speciesKeyByNativeId = speciesKeyByNativeId,
    markSeen = markSeen,
  })
end

-- Materializes one bare species/level foe into a full mon record through
-- the existing wild factory, drawing identity on the world stream exactly
-- like a scripted static encounter. The authored species rides either as its
-- catalog key or as the source's own native species number (ScriptGetVar reads
-- a literal species id), which the mon catalog maps to that key. Nil unless
-- every composed catalog and the world generator are present; production always
-- carries them.
---@return table<string, unknown>? factory, table<string, unknown>? stream, table<string, unknown>? profile
function FieldRuntime:_staticWildKit()
  local catalog = self.monCatalog
  local items = self.itemCatalog
  local cacheFs = self.cacheFs
  if catalog == nil or items == nil or cacheFs == nil or self.monLanguage == nil then
    return nil
  end
  local scripts = self.scripts
  if scripts == nil or scripts.worldState == nil or scripts.worldState.rng == nil then
    return nil
  end
  local profile = self.playerData ~= nil and self.playerData.profile or nil
  local session = self.session
  local sessionMap = session ~= nil and session.currentMap or nil
  if sessionMap == nil or type(profile) ~= "table" then
    return nil
  end
  local WildMonFactory = require("libs.hgss.src.encounters.WildMonFactory")
  local fontDef = assert(self.fontDef, "wild composition borrows the boot font definition")
  local factory = WildMonFactory.new({
    catalog = catalog,
    items = items,
    charmap = fontDef.charmap,
    games = HgssMonService.GAMES,
    languages = HgssMonService.LANGUAGES,
    game = self.versionId,
    language = self.monLanguage,
  })
  local worldRng = scripts.worldState.rng
  local function drawWorldU16(_, _, _)
    return worldRng:nextRaw() % 65536
  end
  return factory, { nextU16 = drawWorldU16 }, profile
end

---@param payload table<string, unknown> wild launch payload naming its species and level
---@param applyLead boolean? thread generation lead facts (scripted singles only; tutorial lessons mint lead-free)
---@return table<string, unknown>? full foe record, nil when uncomposable
function FieldRuntime:_materializeDescriptorFoe(payload, applyLead)
  if type(payload.level) ~= "number" then
    return nil
  end
  local catalog = assert(self.monCatalog, "the wild factory requires the composed mon catalog")
  local species = payload.species
  if type(species) == "number" then
    species = catalog:speciesKeyByNativeId(species)
    if type(species) ~= "string" then
      return nil
    end
  end
  if type(species) ~= "string" then
    return nil
  end
  local factory, stream, profile = self:_staticWildKit()
  if factory == nil then
    return nil
  end
  local met = self:_wildMetContext()
  -- The source wild-battle operand selects the forced shiny identity, and the
  -- fateful launch marks the created foe. Both are authored launch facts, not
  -- presentation choices.
  local args = payload.args
  local forcedShiny = type(args) == "table" and args[1] == 1
  local options = {
    profile = profile,
    ball = "POKE_BALL",
    location = met.location,
    terrain = met.terrain,
    date = met.date,
    forcedShiny = forcedShiny,
    fateful = payload.fateful == true,
  }
  -- Scripted singles generate through the native single-wild path,
  -- which reads the slot-0 lead: a synchronizing, charming, or
  -- compound-eyes lead shapes the foe exactly like a table encounter.
  -- Egg leads arrive with no ability, matching the native state init.
  if applyLead ~= false then
    local leadFacts = self:_encounterLeadFacts()
    if leadFacts.leadAbility == "synchronize" then
      options.leadAbility = "synchronize"
      options.leadNature = leadFacts.leadNature
    elseif leadFacts.leadAbility == "cute_charm" then
      options.leadAbility = "cute_charm"
      options.leadGender = leadFacts.leadGender
    elseif leadFacts.leadAbility == "compoundeyes" then
      options.leadAbility = "compoundeyes"
    end
  end
  return factory:createStatic(species, payload.level --[[@as integer]], stream, options)
end

-- Materializes one catching-tutorial lesson mon like a scripted static
-- foe, then gives it the source OT_ID_RANDOM_NO_SHINY original trainer: a
-- random identity drawn on the world stream that never makes it shiny.
---@param descriptor { species: string, level: integer } fixed lesson content
---@return table<string, unknown> full lesson record
function FieldRuntime:_materializeLessonMon(descriptor)
  local mon = assert(
    self:_materializeDescriptorFoe(descriptor, false),
    "tutorial lessons materialize through the composed wild factory"
  )
  local worldRng = self.scripts.worldState.rng
  local origin = mon.origin --[[@as table<string, unknown>]]
  repeat
    origin.trainerId = worldRng:nextRaw() % 65536 + (worldRng:nextRaw() % 65536) * 65536
  until not Personality.shiny(origin.trainerId --[[@as integer]], mon.personality --[[@as integer]])
  return mon
end

-- Resolves one trainer launch payload into the detached trainer entries the
-- scenario shaper consumes. Entries already carrying their full party
-- records (explicit staged/scripted authoring) ride through untouched;
-- bare native identities resolve through the composed catalog and
-- materializer into detached bundles retaining the native identity, class,
-- ordered party, and controller metadata. Unknown identities fail before
-- any battle publishes; nothing here invents a party.
--
-- The payload's two opponent identities follow
-- src/encounter.c::SetupAndStartTrainerBattle: a second identity naming a
-- different trainer fields two opponents, the same identity fields the native
-- one-trainer double, and no second identity keeps the single-opponent battle.
---@param payload table<string, unknown>
---@return table<string, unknown> scenario-ready trainer payload
function FieldRuntime:_trainerPayload(payload)
  assert(type(payload) == "table", "trainer launches carry their payload")
  local source = payload.trainers
  if source == nil then
    local second = payload.trainer2
    local doubles = type(second) == "number" and second ~= 0
    if doubles and second == payload.trainer then
      -- One native trainer on both opponent slots: a marked single entry,
      -- never two generated copies of the same party.
      source = { { id = payload.trainer, party = payload.party, doubleBattle = true } }
    elseif doubles then
      source = { { id = payload.trainer, party = payload.party }, { id = second } }
    else
      source = { { id = payload.trainer, party = payload.party } }
    end
  end
  assert(type(source) == "table" and #source > 0, "trainer battles field at least one trainer")
  local factory = assert(self._trainerFactory, "trainer launches require their composed trainer materializer")
  local Errors = require("libs.errors.src.Errors")
  local world = self.scripts ~= nil and self.scripts.worldState or nil
  local stream = world ~= nil and world.rng or nil
  assert(type(stream) == "table", "trainer materialization threads the world stream untouched")
  -- The rival display name is the saved profile's rival name; an explicit
  -- staged-launch override wins.
  local rivalName = nil
  local payloadRival = payload["rivalName"]
  if type(payloadRival) == "string" and payloadRival ~= "" then
    rivalName = payloadRival
  else
    rivalName = self.playerData ~= nil and self.playerData.profile.rivalName or nil
  end
  local resolved = {}
  for _, entry in ipairs(source) do
    assert(type(entry) == "table", "trainer entries stay records")
    local item = entry --[[@as table<string, unknown>]]
    do
      local id = item.id
      if id == nil then
        id = payload.trainer
      end
      if type(id) ~= "string" and type(id) ~= "number" then
        Errors.raise("TRAINER_UNKNOWN", "trainer launches name their trainer identity", {
          trainer = tostring(id),
        })
      end
      local bundle = factory:build({
        trainerKey = id,
        rivalName = rivalName,
        storyVariant = item.storyVariant or payload.storyVariant,
        rng = stream,
      })
      -- A staged launch may supply the party records; the trainer
      -- identity still owns its class, name, speech, AI, items, and prize
      -- facts, and the prize levels follow the supplied party.
      local party, partyLevels = bundle.mons, bundle.partyLevels
      if type(item.party) == "table" and #item.party > 0 then
        party = item.party
        partyLevels = {}
        for index, mon in
          ipairs(item.party --[[@as table<integer, table<string, unknown>>]])
        do
          partyLevels[index] = self.monService:derive(mon).level
        end
      end
      resolved[#resolved + 1] = {
        id = id,
        class = bundle.trainerClass,
        name = bundle.name,
        speechSelector = bundle.speechSelector,
        speechKinds = bundle.speechKinds,
        party = party,
        partyLevels = partyLevels,
        prizeMoney = bundle.prizeMoney,
        aiPasses = bundle.aiPasses,
        items = bundle.items,
        -- The launch's own double mark (one trainer on both opponent slots)
        -- survives beside the trainer record's own mark.
        doubleBattle = item.doubleBattle == true or bundle.doubleBattle,
      }
    end
  end
  local partner = nil
  local partnerId = payload.partner
  if type(partnerId) == "number" and partnerId ~= 0 then
    local bundle = factory:build({
      trainerKey = partnerId,
      rivalName = rivalName,
      storyVariant = payload.storyVariant,
      rng = stream,
    })
    partner = {
      id = partnerId,
      class = bundle.trainerClass,
      name = bundle.name,
      party = bundle.mons,
      partyLevels = bundle.partyLevels,
      aiPasses = bundle.aiPasses,
      items = bundle.items,
    }
  end
  return {
    attemptId = payload.attemptId,
    id = payload.id,
    format = payload.format,
    trainers = resolved,
    partner = partner,
    inventories = payload.inventories,
    environment = payload.environment,
    formatState = payload.formatState,
  }
end

-- One detached deep copy of a plain record tree, shared by the
-- poison staging below and the contest held-snapshot freezes.
---@param record unknown
---@return unknown copy
local function copyPoisonRecord(record)
  if type(record) ~= "table" then
    return record
  end
  local out = {}
  for key, value in pairs(record) do
    out[key] = copyPoisonRecord(value)
  end
  return out
end

-- Validates one special-capture launch context against its owning
-- session BEFORE the battle starts: the context must name the live
-- safari visit or bug-contest session and carry exactly the ball
-- counter that owner currently publishes. A stale, foreign, or
-- counter-mismatched context refuses here, never after the battle
-- has published its irreversible effects.
---@param context unknown capture context carried by the launch payload
function FieldRuntime:_validateSpecialCaptureAdmission(context)
  if context == nil then
    return
  end
  assert(type(context) == "table", "special capture launches carry their context as a record")
  local record = context --[[@as table<string, unknown>]]
  if record.mode == "safari" then
    local safari = assert(self.safariZone, "a safari battle launch requires its safari zone owner")
    local admitted = safari:admitBattle()
    assert(
      record.sessionId == admitted.sessionId and record.ballsRemainingBefore == admitted.ballsRemainingBefore,
      "a safari battle launch carries the live visit admission"
    )
  elseif record.mode == "contest" then
    local contest = assert(self.bugContest, "a contest battle launch requires its contest session owner")
    local admitted = contest:admitBattle()
    assert(
      record.sessionId == admitted.sessionId and record.ballsRemainingBefore == admitted.ballsRemainingBefore,
      "a contest battle launch carries the live session admission"
    )
  else
    error("special capture launches name a known special mode", 0)
  end
end

---@param args table<string, unknown>
---@return table<string, unknown> the owned application battle lifetime
function FieldRuntime:startBattle(args)
  local request = type(args) == "table" and args.request or nil
  local payload = type(request) == "table" and request.payload or nil
  self:_validateSpecialCaptureAdmission(type(payload) == "table" and payload.captureContext or nil)
  local battle = self.battleCoordinator:startBattle(args)
  if self.incomingCalls ~= nil then
    self.incomingCalls:resetIfActive("battle")
  end
  return battle
end

function FieldRuntime:_reconcileBattleGate()
  self.battleCoordinator:reconcileBattleGate()
end

-- Accepts one complete battle only after its native consequences are
-- committed. The returned decision is consumed by the path-specific field
-- envelope; this boundary owns only launch result and wallet adoption.
---@param launch table<string, unknown>? the active field launch, when present
---@param battle table<string, unknown> the matching live battle
---@param status table<string, unknown> terminal battle status
---@return { result: string, sourceResult: integer, nativeOutcome: integer, receipt: table<string, unknown>, successful: boolean, specialDecision: table<string, unknown>? }
function FieldRuntime:acceptCommittedBattleStatus(launch, battle, status)
  assert(self.battleCoordinator:activeBattle() == battle, "only the owned battle can settle its field launch")
  assert(status.phase == "complete", "only a complete battle can be accepted")
  local receipt = status.outcomeReceipt
  assert(type(receipt) == "table" and receipt.committed == true, "battle completed without a committed outcome receipt")
  local result = assert(status.result, "committed battle status requires its result")
  local sourceResult = assert(status.sourceResult, "committed battle status requires its source result")
  local nativeOutcome = assert(status.nativeOutcome, "committed battle status requires its native outcome code")
  if launch ~= nil then
    launch.result = result
    launch.sourceResult = sourceResult
    launch.nativeOutcome = nativeOutcome
    -- The committed consequence plan rides the launch record so the
    -- settled battle publishes one observable receipt.
    launch.rewards = receipt.rewards
    self.battleCoordinator:adoptCommittedPlayerMoney(launch, receipt)
  end
  -- A battle that queued a Mom gift hurries its call exactly like the
  -- source ringSoon behind FieldSystem_DepositBattleMoneyToMomsSavings:
  -- the durable flag already committed with the receipt, and only the
  -- transient eligibility clock still needs the hurry.
  local settledPokegear = receipt.pokegear
  if type(settledPokegear) == "table" and settledPokegear.triggered == true and self.incomingCalls ~= nil then
    self.incomingCalls:setTrigger(self:_pokegearTriggerKey(12), true)
  end
  -- The source raises Bill's and Oak's calls from the same
  -- copy-results settlement (encounter.c); the catching tutorial
  -- discards its results and raises neither. Contest and safari
  -- receipts raise them only on a capture, at their session
  -- continuations below -- never on a run, a knockout, or a spent
  -- final ball.
  local launchRequest = type(launch) == "table" and launch.request or nil
  if
    receipt.mode ~= "contest"
    and receipt.mode ~= "safari"
    and not (type(launchRequest) == "table" and launchRequest.kind == "tutorial")
  then
    self:_raisePostBattlePhoneTriggers()
  end
  -- A committed roaming battle publishes its lifecycle word in this same
  -- publication step: 0 while roaming, 1 caught and 2 defeated. A rejected or stale
  -- outcome never returns a receipt, so it reaches no variable and leaves the
  -- stored record on its last known-good state.
  local settledRoamer = receipt.roamer
  if type(settledRoamer) == "table" then
    self:_publishRoamerStatus(settledRoamer --[[@as table<string, unknown>]])
  end
  -- A special-capture receipt routes to its admitted session owner in
  -- this same publication step: contest candidates stay detached and
  -- safari balls settle, exactly once per launch. The committer
  -- already published every party/storage consequence.
  if receipt.mode == "contest" and not (launch ~= nil and launch.specialReceiptDispatched == true) then
    local contest = assert(self.bugContest, "a contest battle receipt requires its contest session owner")
    local decision = contest:applyBattleReceipt(receipt)
    if decision.kind == "candidate_choice" then
      -- encounter.c raises Bill's PC-full and Oak's dex-progress
      -- opportunities on the capture itself, after launching the
      -- comparison prompt; the eligibility checks own the gates.
      self:_raisePostBattlePhoneTriggers()
    end
    if launch ~= nil then
      launch.specialReceiptDispatched = true
      -- The activity continuation (candidate choice, judging end)
      -- rides the launch exactly once; the coordinator consumes it
      -- at its publication point instead of dropping it here.
      launch.specialDecision = decision
    end
  elseif receipt.mode == "safari" and not (launch ~= nil and launch.specialReceiptDispatched == true) then
    local safari = assert(self.safariZone, "a safari battle receipt requires its safari zone owner")
    local decision = safari:acceptBattleReceipt(receipt)
    if decision.caught == true then
      -- encounter.c Task_SafariEncounter raises Bill's PC-full and
      -- Oak's dex-progress opportunities only on a capture.
      self:_raisePostBattlePhoneTriggers()
    end
    if launch ~= nil then
      launch.specialReceiptDispatched = true
      launch.specialDecision = decision
    end
  end
  -- The native post-wild-battle step relocates active slots standing on the
  -- player's current map, before reveal and before a new field capture is
  -- possible. A roaming battle always relocates its co-located peers; an
  -- ordinary wild battle takes the source 30% gate. Trainer battles never
  -- move roamers. Exactly one relocation runs per accepted battle: the
  -- lifecycle disposes the battle after this step, so duplicate receipt
  -- polls cannot move twice.
  self:_relocateRoamersAfterBattle(launch, receipt)
  return {
    result = result,
    sourceResult = sourceResult,
    nativeOutcome = nativeOutcome,
    receipt = receipt,
    specialDecision = type(launch) == "table" and launch.specialDecision or nil,
    successful = result ~= "loss" and result ~= "draw",
  }
end

-- Consumes one launch's special-capture continuation exactly once at
-- the coordinator's publication point. A safari warp decision first
-- starts the saved dynamic-warp transition through the field
-- transition owner (the native balls-out miss warps to the recorded
-- entrance and only queues std_safari_enter once the change-map
-- completes; that script itself only finishes the visit, it does
-- not warp), so its closing script queues from the pending warp
-- slot _flushPendingSafariWarpScript drains once the transition
-- commits. Return decisions queue immediately through the scheduler.
-- A contest candidate choice stays pending in its owner for the
-- explicit resolution path. The launch reads consumed only after
-- every consequential handoff succeeded: an absent scheduler, an
-- unresolvable script, or a missing dynamic destination fails
-- explicitly and leaves the continuation retryable instead of
-- stranding the player mid-visit.
---@param launch table<string, unknown> the settled launch record
---@return table<string, unknown>? the consumed continuation decision
function FieldRuntime:consumeSpecialCaptureDecision(launch)
  if type(launch) ~= "table" then
    return nil
  end
  local decision = launch.specialDecision
  if type(decision) ~= "table" or launch.specialDecisionConsumed == true then
    return decision
  end
  if decision.kind == "candidate_choice" then
    -- An unresolved contest candidate never publishes: the stamped
    -- child completion resolves it first, and only the resolved
    -- continuation reaches this boundary.
    error("a contest candidate choice precedes publication", 0)
  end
  -- Resolve (and thereby validate) the closing script before any
  -- consequential step, so an unresolvable continuation fails with
  -- the warp unstarted and stays retryable.
  local scheduler = nil
  local composed = nil
  if type(decision.script) == "string" then
    scheduler = assert(
      self.scripts ~= nil and self.scripts.scheduler or nil,
      "a special-capture continuation requires the script scheduler"
    )
    -- Zone decisions name standard scripts by their bare symbol;
    -- the composition registry keys them under the common owner.
    local scriptId = decision.script
    if not scriptId:find(".", 1, true) then
      scriptId = "common." .. scriptId
    end
    composed = scheduler:resolveComposition(scriptId)
    assert(composed ~= nil, "the special-capture continuation script resolves: " .. decision.script)
  end
  if decision.kind == "warp" then
    local travel = assert(self.fieldTravel, "the safari balls-out warp requires the travel owner")
    local dynamicWarp = travel:dynamicWarp()
    assert(dynamicWarp ~= nil, "the safari balls-out warp requires an established dynamic warp destination")
    local session = assert(self.session, "the safari balls-out warp requires the live field session")
    local transition = assert(session.transition, "the safari balls-out warp requires the field transition owner")
    local sourceMap = assert(session.currentMap, "the safari balls-out warp requires the live source map")
    transition:start(sourceMap, {
      warp = {
        index = 0,
        destinationMapId = sourceMap.mapId,
        destinationWarpId = WarpSystem.DYNAMIC_WARP_SENTINEL,
      },
    }, dynamicWarp.direction)
    -- The entrance script queues only after the destination commits
    -- (native sequencing); the pending slot below is the continuation
    -- handoff the update loop flushes at transition idle.
    self._pendingSafariWarpScript = composed
    launch.specialDecisionConsumed = true
    return decision
  end
  if composed ~= nil then
    assert(scheduler ~= nil, "a special-capture continuation requires the script scheduler")
    if scheduler:foregroundEnvironmentId() ~= nil then
      -- A foreground environment (the scripted encounter's own
      -- environment) still owns the field. Transfer the mandatory
      -- close into the runtime's owned deferred slot and mark the
      -- launch consumed: the coordinator drops its launch record at
      -- publication, so an unconsumed-on-launch retry would strand
      -- the visit forever. _flushPendingSafariExitScript queues the
      -- close exactly once when the foreground frees.
      assert(self._pendingSafariExitScript == nil, "a deferred safari exit continuation is already owned")
      self._pendingSafariExitScript = composed
      launch.specialDecisionConsumed = true
      return decision
    end
    scheduler:createForeground(composed, nil, self.session ~= nil and self.session.tick or 0)
  end
  launch.specialDecisionConsumed = true
  return decision
end

-- Queues a deferred safari exit close (storage-full or final-ball
-- return) once the foreground environment that owned the settled
-- scripted battle has released the field. Exactly-once: the slot
-- clears only after the foreground script queues, and battle
-- admission stays closed while the slot is owned (launchBattle).
---@return boolean flushed true when the pending close queued this call
function FieldRuntime:_flushPendingSafariExitScript()
  local composed = self._pendingSafariExitScript
  if composed == nil then
    return false
  end
  local scheduler = assert(
    self.scripts ~= nil and self.scripts.scheduler or nil,
    "a deferred safari exit close requires the script scheduler"
  )
  if scheduler:foregroundEnvironmentId() ~= nil then
    return false
  end
  scheduler:createForeground(composed, nil, self.session ~= nil and self.session.tick or 0)
  self._pendingSafariExitScript = nil
  return true
end

-- Queues the deferred entrance script once its warp transition has
-- committed (idle phase): the native task sequences ChangeMap
-- completion before std_safari_enter, so the closing script never
-- runs against the departing safari map. No pending script, or a
-- still-running transition, is a no-op; the queue happens exactly
-- once because the pending slot clears on success.
---@return boolean flushed true when the pending script queued this call
function FieldRuntime:_flushPendingSafariWarpScript()
  local composed = self._pendingSafariWarpScript
  if composed == nil then
    return false
  end
  local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
  local transition = self.session ~= nil and self.session.transition or self.transition
  if transition ~= nil and transition.phase ~= FieldTransition.PHASES.idle then
    return false
  end
  local scheduler = assert(
    self.scripts ~= nil and self.scripts.scheduler or nil,
    "a special-capture continuation requires the script scheduler"
  )
  scheduler:createBackground(composed, nil, self.session ~= nil and self.session.tick or 0)
  self._pendingSafariWarpScript = nil
  return true
end

function FieldRuntime:updateBattle()
  return self.battleCoordinator:updateBattle()
end

function FieldRuntime:lastBattleResult()
  local coordinator = self.battleCoordinator
  return coordinator ~= nil and coordinator:lastBattleResult() or nil
end

---@param launchId string
---@return table<string, unknown>? status record
function FieldRuntime:battleStatus(launchId)
  local coordinator = self.battleCoordinator
  return coordinator ~= nil and coordinator:battleStatus(launchId) or nil
end

-- The contest admission for one producer-prepared encounter, shared by
-- the step and forced (Sweet Scent) launch lanes: the encounter service
-- records the attempt method canonically under `provenance.method` with
-- the prepared attempt identity, and only that shape admits. A
-- contest-prepared encounter whose hunt custody, flag, or attempt no
-- longer matches refuses loudly instead of falling through to an
-- ordinary capture over the reduced party. Ordinary encounters return
-- nil and keep their existing admission.
---@param encounter table<string, unknown> producer-prepared encounter record
---@param attemptId integer? launch attempt identity to match, when carried
---@return table<string, unknown>? captureContext admitted contest context
---@return table<string, unknown>? heldMon detached held-catch snapshot
function FieldRuntime:_contestPreparedAdmission(encounter, attemptId)
  local provenance = encounter.provenance
  if type(provenance) ~= "table" or provenance.method ~= "bug_contest" then
    return nil, nil
  end
  assert(
    provenance.attemptId ~= nil and provenance.attemptId == encounter.id,
    "contest-prepared encounters carry their producer attempt identity"
  )
  assert(attemptId == nil or attemptId == encounter.id, "a contest battle launch carries the prepared attempt identity")
  assert(self:_liveContestHunt(), "a contest-prepared encounter launches only inside the live hunt")
  local contest = assert(self.bugContest, "contest-prepared encounters require their contest session owner")
  local context = contest:admitBattle()
  local held = contest:heldMon()
  if held ~= nil then
    return context, copyPoisonRecord(held)
  end
  return context, nil
end

---@param spec table<string, unknown>
---@return string launch identity
function FieldRuntime:launchBattle(spec)
  assert(self._pendingSafariExitScript == nil, "a safari visit close is pending: no new battle admits before it")
  local details = type(spec) == "table" and spec.details or nil
  -- A script wild launch that authored no foe (the fishing and scent
  -- lanes) battles the prepared encounter held for it: stage the same
  -- prepared-record projection the step path carries so transition
  -- selection, music, and admission read its species.
  local held = self.pendingEncounter
  if
    type(spec) == "table"
    and spec.kind == "wild"
    and held ~= nil
    and (details == nil or (type(details) == "table" and details.species == nil and details.mon == nil))
  then
    local prepared = self:wildLaunchDetails(held)
    local stagedDetails = {}
    for key, value in pairs(details or {}) do
      stagedDetails[key] = value
    end
    for key, value in pairs(prepared) do
      if stagedDetails[key] == nil then
        stagedDetails[key] = value
      end
    end
    local staged = {}
    for key, value in pairs(spec) do
      staged[key] = value
    end
    staged.details = stagedDetails
    spec = staged
    details = stagedDetails
  end
  -- A wild launch inside a live safari visit (the fishing-bite and
  -- scripted-encounter lanes) admits through the visit owner here,
  -- so the executed battle always carries the safari context;
  -- launches that already carry one validate against the owner.
  if
    type(spec) == "table"
    and spec.kind == "wild"
    and type(details) == "table"
    and details.captureContext == nil
    and self.safariZone ~= nil
    and self.safariZone:isActive()
  then
    local admitted = {}
    for key, value in pairs(details) do
      admitted[key] = value
    end
    admitted.captureContext = self.safariZone:admitBattle()
    local staged = {}
    for key, value in pairs(spec) do
      staged[key] = value
    end
    staged.details = admitted
    spec = staged
    details = admitted
  end
  -- A wild launch over an authorized contest-prepared encounter
  -- (the Sweet Scent lane) admits through the session owner here,
  -- so the executed battle always carries the contest context and
  -- the frozen held snapshot. Arbitrary authored launches never
  -- acquire a contest context they did not prepare.
  if
    type(spec) == "table"
    and spec.kind == "wild"
    and type(details) == "table"
    and details.captureContext == nil
    and self.pendingEncounter ~= nil
  then
    local pending = self.pendingEncounter --[[@as table<string, unknown>]]
    local contestContext, contestHeld = self:_contestPreparedAdmission(pending, details.attemptId)
    if contestContext ~= nil then
      local admitted = {}
      for key, value in pairs(details) do
        admitted[key] = value
      end
      admitted.captureContext = contestContext
      if contestHeld ~= nil then
        admitted.contestHeldMon = contestHeld
      end
      local staged = {}
      for key, value in pairs(spec) do
        staged[key] = value
      end
      staged.details = admitted
      spec = staged
      details = admitted
    end
  end
  self:_validateSpecialCaptureAdmission(type(details) == "table" and details.captureContext or nil)
  return self.battleCoordinator:launchBattle(spec)
end

function FieldRuntime:cancelPendingEncounter()
  return self.battleCoordinator:cancelPendingEncounter()
end

-- The one roamer transition publication: the source records the arrival
-- and the map the player left, then connects a connection entry's roamer
-- movement, randomizes every active roamer on the explicit fly warp, and
-- moves nothing on an ordinary warp. The world random stream is the one
-- shared generator. Called only from a committed transition, so a failed
-- or abandoned transition mutates nothing.
---@param form string connection, ordinary or fly
---@param sourceMapId integer the map the player left
---@param destinationMapId integer the map the player entered
function FieldRuntime:publishRoamerTransition(form, sourceMapId, destinationMapId)
  local roamers = self.roamerState
  if type(roamers) ~= "table" then
    return
  end
  local scripts = self.scripts
  local rng = scripts ~= nil and scripts.worldState ~= nil and scripts.worldState.rng or nil
  assert(type(rng) == "table", "roamer transitions draw from the world random stream")
  -- FieldSystem_ResetStateOnMapConnection skips the roamer history and
  -- location update while the safari system flag stands.
  if form == "connection" then
    local events = self.eventState
    local flagId = FieldScriptSymbols.flagsByName.FLAG_SYS_SAFARI
    if
      type(events) == "table"
      and type(events.isFlagSet) == "function"
      and flagId ~= nil
      and events:isFlagSet(flagId) == true
    then
      return
    end
  end
  roamers:notePlayerLocation(form, destinationMapId, sourceMapId)
  if form == "connection" then
    roamers:updateOnConnectionEntry(rng)
  elseif form == "fly" or form == "teleport" then
    roamers:randomizeLocations(rng)
  end
end

-- The source status word per roamer lifecycle
-- (field_roamer.c::VAR_ROAMER_*_STATUS): a roaming slot reads 0, a captured
-- one 1 and a defeated one 2. The same publication that records the slot
-- writes its word, so a script reading the word sees its own committed state.
local ROAMER_STATUS_BY_LIFECYCLE = { roaming = 0, caught = 1, defeated = 2 }

-- The source variable identity of one roamer lifecycle word, resolved through
-- the compiled field symbols by the slot's own species. Only the four source
-- slots own a word: a custom roamer species answers nil.
---@param species string the roamer's species key
---@return integer? the source lifecycle variable, nil without one
local function roamerStatusVariable(species)
  local id = FieldScriptSymbols.variablesByName["VAR_ROAMER_" .. species .. "_STATUS"]
  if type(id) ~= "number" then
    return nil
  end
  return id --[[@as integer]]
end

-- Publishes one roamer's lifecycle word through the script world. Called from
-- the same step that commits the record, so no second publication exists.
-- Only the native slot that owns a source lifecycle word publishes it:
-- custom records of the same species leave the retail variable untouched.
---@param record table<string, unknown> the committed roamer record
function FieldRuntime:_publishRoamerStatus(record)
  local native = record.native
  if type(native) ~= "table" or type(native.slot) ~= "number" then
    return
  end
  local species = assert(record.mon.species, "roamer records carry their species")
  assert(type(species) == "string", "roamer species are catalog keys")
  local status = assert(ROAMER_STATUS_BY_LIFECYCLE[assert(record.lifecycle)], "roamer records carry a known lifecycle")
  -- Assert the native slot/species combination through the compiled slot
  -- fact when the roamer owner is composed: a slot whose source species
  -- differs from the record never writes the retail word.
  local roamers = self.roamerState
  if roamers ~= nil and type(roamers.nativeSlot) == "function" then
    local ok, fact = pcall(roamers.nativeSlot, roamers, native.slot)
    if not ok or type(fact) ~= "table" or fact.species ~= species then
      return
    end
  end
  local variable = roamerStatusVariable(species)
  if variable == nil then
    return
  end
  local world = assert(self.scripts and self.scripts.worldState, "roamer status publishes through the script world")
  world:setVar(variable, status)
end

-- The source post-wild-battle relocation (field_move_cut_in_effects.c::
-- Roamers_UpdateAfterBattle): a roaming battle relocates every active slot
-- on the player's current map, and an ordinary wild battle takes the
-- source 30% gate for the same relocation. The world RNG is the one shared
-- generator, drawn at this native boundary before reveal.
---@param launch table<string, unknown>? the accepted field launch, when present
---@param receipt table<string, unknown> the committed outcome receipt
function FieldRuntime:_relocateRoamersAfterBattle(launch, receipt)
  -- src/encounter.c::Task_BugContestEncounter and Task_SafariEncounter
  -- carry no Roamers_UpdateAfterBattle step: a contest or safari
  -- settlement never takes the ordinary wild relocation gate, not even
  -- its RNG draw.
  if receipt.mode == "contest" or receipt.mode == "safari" then
    return
  end
  local roamers = self.roamerState
  if type(roamers) ~= "table" or type(roamers.relocateFromMap) ~= "function" then
    return
  end
  local isRoamerBattle = type(receipt.roamer) == "table"
  local isWildBattle = false
  if launch ~= nil and type(launch.request) == "table" then
    isWildBattle = launch.request.kind == "wild"
  end
  if not isRoamerBattle and not isWildBattle then
    return
  end
  local session = self.session
  local map = session ~= nil and session.currentMap or nil
  local mapId = type(map) == "table" and map.mapId or nil
  if type(mapId) ~= "number" then
    return
  end
  local scripts = self.scripts
  local rng = scripts ~= nil and scripts.worldState ~= nil and scripts.worldState.rng or nil
  if type(rng) ~= "table" then
    return
  end
  if isRoamerBattle then
    roamers:relocateFromMap(mapId, rng)
    return
  end
  -- Ordinary wild battles consume the source relocation gate draw: a value
  -- below 30 in 100 relocates the co-located slots.
  local raw = rng.nextRaw
  if type(raw) ~= "function" then
    return
  end
  if (raw(rng) % 100) < 30 then
    roamers:relocateFromMap(mapId, rng)
  end
end

-- Materializes one native roamer's identity through the ordinary static
-- creation owner: the source mints roamers with a plain creation call
-- (field_roamer.c Save_CreateRoamerByID), so no lead ability ever shapes
-- them; identity, individual values, and held item draw on the world stream.
---@param fact { species: string, level: integer }
---@return table<string, unknown>? the created mon, nil when uncomposable
function FieldRuntime:_materializeNativeRoamer(fact)
  local factory, stream, profile = self:_staticWildKit()
  if factory == nil then
    return nil
  end
  local met = self:_wildMetContext()
  return factory:createStatic(fact.species, fact.level, stream, {
    profile = profile,
    ball = "POKE_BALL",
    location = met.location,
    terrain = met.terrain,
    date = met.date,
  })
end

-- Source ScrCmd_CreateRoamer: creates one native roamer slot from the compiled
-- source slot facts. The roamer owner admits the target first, the roaming mon
-- materializes once through the ordinary creation owner, the owner records it
-- with its route and full battle health, and the slot's status word publishes
-- in the same step. A defeated slot is the ending's legitimate recreation
-- target; a roaming or captured one is never silently created twice.
---@param slot integer source slot index
---@return table<string, unknown> the created record
function FieldRuntime:createNativeRoamer(slot)
  local roamers = assert(self.roamerState, "roamer creation requires the field roamer owner")
  local scripts = assert(self.scripts, "roamer creation requires the field scripts")
  local rng = assert(scripts.worldState and scripts.worldState.rng, "roamer creation draws from the world stream")
  local record = roamers:createNativeSlot(slot, function(fact)
    return assert(self:_materializeNativeRoamer(fact), "roamer creation requires the composed mon catalogs")
  end, rng)
  self:_publishRoamerStatus(record)
  return record
end

-- Marks the warp that is about to start as the source's Fly warp. The
-- world-swap commit consumes the mark: a Fly warp records the raw arrival
-- and departure identities and randomizes every active roamer, while an
-- ordinary warp only records the history.
function FieldRuntime:beginFlyWarp()
  assert(self.pendingWarpForm == nil, "a field warp already names its source form")
  self.pendingWarpForm = "fly"
end

-- The source teleport return warp randomizes every active roamer like fly,
-- with its own transition identity so return moves stay distinguishable
-- from ordinary warps and from Dig, which moves nothing.
function FieldRuntime:beginTeleportWarp()
  assert(self.pendingWarpForm == nil, "a field warp already names its source form")
  self.pendingWarpForm = "teleport"
end

-- Composes the concrete encounter service over a compiled encounter
-- catalog, sharing the live party, catalogs, and roamer state. Field
-- boot composes it from generated data; a missing or invalid payload
-- fails the boot instead of leaving the service absent.
---@param compiled table<string, unknown> compiled encounter catalog record
function FieldRuntime:composeEncounters(compiled)
  local HgssEncounterCatalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")
  local WildMonFactory = require("libs.hgss.src.encounters.WildMonFactory")
  local HgssEncounterService = require("libs.hgss.src.encounters.HgssEncounterService")
  local catalog = HgssEncounterCatalog.new(compiled)
  local fontDef = assert(self.fontDef, "encounter composition borrows the boot font definition")
  local monCatalog = assert(self.monCatalog, "encounter composition requires the mon catalog")
  local factory = WildMonFactory.new({
    catalog = monCatalog,
    items = assert(self.itemCatalog, "encounter composition requires the item catalog"),
    charmap = fontDef.charmap,
    games = HgssMonService.GAMES,
    languages = HgssMonService.LANGUAGES,
    game = self.versionId,
    language = self.monLanguage,
  })
  -- Magnet-pull/static coercion reads live slot types from the mon
  -- catalog, mirroring the native base-stat scan at selection time:
  -- the encounter tables carry no duplicated type data.
  local function slotTypes(species, form)
    return monCatalog:form(species, form).types
  end
  -- Native MON_DATA_LEVEL derives the current level from stored
  -- experience; met.level is historical met data and never advances on
  -- level-up.
  local Experience = require("libs.mons.src.gen4.Experience")
  local function currentLevel(mon)
    assert(type(mon) == "table" and type(mon.species) == "string", "the party lead names its species")
    local species = monCatalog:species(mon.species)
    assert(
      type(species) == "table" and type(species.growthCurve) == "string",
      "the lead species names its growth curve"
    )
    local curve = monCatalog:growthCurve(species.growthCurve)
    assert(type(mon.experience) == "number", "the lead carries experience")
    return Experience.level(curve, mon.experience --[[@as integer]])
  end
  self._encounters = HgssEncounterService.new({
    catalog = catalog,
    wildFactory = factory,
    roamers = assert(self.roamerState, "encounter composition requires its roamer state"),
    game = self.versionId,
    speciesTypes = slotTypes,
    levelOf = currentLevel,
  })
  self._encounterCatalog = catalog
  self._outbreakOptions = nil
  self:_ensureOutbreakOptions()
end

-- Composes the concrete trainer materializer over a compiled trainer
-- catalog, sharing the domain mon catalog and creation policy. Field
-- boot composes it from generated data; a missing or invalid payload
-- fails the boot instead of leaving trainer launches uncomposed.
---@param compiled table<string, unknown> compiled trainer catalog record
function FieldRuntime:composeTrainers(compiled)
  local HgssTrainerCatalog = require("libs.hgss.src.battle.HgssTrainerCatalog")
  local HgssTrainerFactory = require("libs.hgss.src.battle.HgssTrainerFactory")
  local catalog = HgssTrainerCatalog.new(compiled)
  local fontDef = assert(self.fontDef, "trainer composition borrows the boot font definition")
  self._trainerCatalog = catalog
  self._trainerFactory = HgssTrainerFactory.new({
    catalog = catalog,
    monCatalog = assert(self.monCatalog, "trainer composition requires the mon catalog"),
    charmap = fontDef.charmap,
    games = HgssMonService.GAMES,
    languages = HgssMonService.LANGUAGES,
    game = self.versionId,
    language = assert(self.monLanguage, "trainer composition requires the mon language"),
  })
end

-- Names one trainer template's class without materializing its party:
-- battle-music selection reads the class while the factory keeps owning
-- party builds and their randomness. Unknown trainers answer nil so the
-- caller keeps the ordinary default instead of guessing.
---@param key string|integer trainer identity behind the lookup
---@return string? trainer class key, nil for unknown trainers or before composition
function FieldRuntime:trainerClassFor(key)
  local catalog = self._trainerCatalog
  if catalog == nil then
    return nil
  end
  local ok, template = pcall(function()
    local HgssTrainerCatalog = require("libs.hgss.src.battle.HgssTrainerCatalog")
    return HgssTrainerCatalog.trainer(catalog, key)
  end)
  if not ok or type(template) ~= "table" then
    return nil
  end
  if type(template.trainerClass) == "string" and template.trainerClass ~= "" then
    return template.trainerClass --[[@as string]]
  end
  return nil
end

-- Runs one encounter attempt over the composed service. Without a service
-- (or while a battle or preparation owns the field) there is nothing to
-- attempt. A prepared encounter is held exactly once under its attempt
-- identity; later steps skip until it is consumed or released. Maps
-- without tables miss instead of faulting: no table means no encounter.
---@param context table<string, unknown> encounter attempt context
---@return table<string, unknown>? attempt result
function FieldRuntime:attemptEncounter(context)
  local service = self._encounters
  if service == nil then
    return nil
  end
  if self.battleCoordinator:hasBattleWork() or self.pendingEncounterId ~= nil then
    return nil
  end
  local worldState = assert(self.scripts, "encounter attempts require their script platform").worldState
  local worldRng = assert(worldState.rng, "encounter attempts draw from the world generator")
  local function drawU16(_, _, _)
    return worldRng:nextRaw() % 65536
  end
  local stream = { nextU16 = drawU16 }
  -- The lookup identity stays the encounter table member; the origin
  -- record rides beside it so selection never moves. The caller's record
  -- is staged, never mutated, and an explicitly supplied record wins.
  local admitted = context
  if type(context) == "table" then
    admitted = {}
    for key, value in pairs(context) do
      admitted[key] = value
    end
    if admitted.met == nil then
      admitted.met = self:_wildMetContext()
    end
    assert(admitted.mapId == context.mapId)
    -- The launch environment carries the encounter facts the conditional
    -- balls read: the frozen battle time of day (the Dusk Ball, behind
    -- the retail BattleSetup capture) and a hooked encounter (the Lure
    -- Ball). Slot selection keeps the live encounter band above.
    if type(context.environment) == "table" then
      local environment = {}
      for key, value in pairs(context.environment) do
        environment[key] = value
      end
      environment.timeOfDay = self:battleTimeOfDay()
      environment.fished = context.method == "fish" or context.movement == "fish"
      admitted.environment = environment
    end
  end
  local Errors = require("libs.errors.src.Errors")
  local ok, result = pcall(service.attempt, service, admitted, stream)
  if not ok then
    if Errors.is(result) and result.code == "ENCOUNTER_MISSING_TABLE" then
      return { kind = "miss", reason = "no_table" }
    end
    error(result, 0)
  end
  assert(type(result) == "table", "attempts answer with a result record")
  if result.kind == "prepared" then
    self.pendingEncounterId = result.attemptId
    self.pendingEncounter = result.encounter
  end
  return result
end

-- The validated semantic radio role projection for the adopted companion
-- catalog, built once per immutable supplied binding record. A catalog
-- without a binding projects nothing; a malformed or incomplete binding
-- fails through the binding owner instead of yielding a silent no-effect
-- answer.
---@return RadioAudioBindings|nil
function FieldRuntime:_radioAudioBindings()
  local catalog = self.pokegearCatalog
  local record = type(catalog) == "table" and catalog.radioAudio or nil
  if record == nil then
    return nil
  end
  if self._radioAudioBindingRecord ~= record then
    ---@cast record table<string, unknown>
    self._radioAudioBinding = RadioAudioBindings.new(record)
    self._radioAudioBindingRecord = record
  end
  return self._radioAudioBinding
end

-- The current semantic radio music effect behind live encounters and the
-- script music query: the canonical radio symbol latched by the audio owner
-- projected through the supplied role binding into the one shared
-- sequence-to-effect mapping. Frame-read-only; never restarts, resumes,
-- or polls audio. Without audio there is no effect.
---@return string the semantic music effect
function FieldRuntime:_currentRadioEffect()
  local audio = self.audio
  local PokegearRadioEffects = require("game.hgss.src.pokegear.PokegearRadioEffects")
  if type(audio) ~= "table" then
    return PokegearRadioEffects.fromSequence(nil)
  end
  assert(type(audio.currentRadioSymbol) == "function", "field audio exposes its canonical radio symbol")
  local symbol = audio:currentRadioSymbol()
  if symbol == nil then
    return PokegearRadioEffects.fromSequence(nil)
  end
  local binding = self:_radioAudioBindings()
  if binding == nil then
    local Errors = require("libs.errors.src.Errors")
    Errors.raise(
      "POKEGEAR_RADIO_AUDIO_BINDING_MISSING",
      "the current radio symbol requires the supplied radio audio role binding",
      { symbol = symbol }
    )
  end
  local resolvedBinding = assert(binding, "the current radio symbol requires the supplied radio audio role binding")
  return PokegearRadioEffects.fromSequence(resolvedBinding:roleForSymbol(symbol))
end

-- Answers the source radio script query for one semantic effect: exact
-- comparison against the retained audio latch on the calling tick. The
-- query mutates no world or actor state. This is the script-service
-- boundary the opcode adapter consumes; encounters read the same mapping
-- through preparation.
---@param effect string the semantic music effect under test
---@return boolean
function FieldRuntime:radioMusicIs(effect)
  assert(type(effect) == "string", "radio music queries compare a semantic effect")
  return self:_currentRadioEffect() == effect
end

-- The Alph encounter facts for one map: the four puzzle flags and the
-- caught Unown forms read live, resolved through the source map rules.
-- Off the gated maps there are no facts and attempts carry no Alph state.
---@param mapSymbol string
---@return table<string, unknown>? facts for the encounter attempt, or nil
function FieldRuntime:_alphEncounterFacts(mapSymbol)
  local dex = self.dexKnowledge
  local events = self.eventState
  if dex == nil or events == nil then
    return nil
  end
  local flagsByName = FieldScriptSymbols.flagsByName
  local flags = {
    events:isFlagSet(assert(flagsByName.FLAG_SYS_ALPH_PUZZLE_KABUTO, "the Kabuto puzzle flag identity")),
    events:isFlagSet(assert(flagsByName.FLAG_SYS_ALPH_PUZZLE_AERODACTYL, "the Aerodactyl puzzle flag identity")),
    events:isFlagSet(assert(flagsByName.FLAG_SYS_ALPH_PUZZLE_OMANYTE, "the Omanyte puzzle flag identity")),
    events:isFlagSet(assert(flagsByName.FLAG_SYS_ALPH_PUZZLE_HO_OH, "the Ho-Oh puzzle flag identity")),
  }
  return AlphRules.encounterFacts(mapSymbol, flags, dex:caughtVariants("UNOWN"))
end

-- Builds the immutable daily outbreak choices once over the compiled
-- catalog, the live world ids, the encounter catalog's factual replacement
-- options, and the supplied source order. Every order entry keeps its
-- source index (see the selection in currentOutbreak); an entry whose
-- factual methods admit nothing simply projects no event on its days.
-- A compiled binding or order entry that no longer matches the world
-- catalog is corrupt generated data and fails loudly instead of yielding
-- an unrelated map; missing owners before normal composition simply
-- expose no event.
---@return table<integer, table<string, unknown>>? choices
function FieldRuntime:_ensureOutbreakOptions()
  if self._outbreakOptions ~= nil then
    return self._outbreakOptions
  end
  local catalog = self.pokegearCatalog
  local encounters = self._encounterCatalog
  local loader = self.mapLoader
  local world = type(loader) == "table" and loader.world or nil
  if type(catalog) ~= "table" or type(encounters) ~= "table" or type(world) ~= "table" then
    return nil
  end
  local Errors = require("libs.errors.src.Errors")
  local function invalid(message, context)
    Errors.raise("OUTBREAK_PROJECTION_INVALID", message, context or {})
  end
  local outbreakMaps = catalog.outbreakMaps
  if type(outbreakMaps) ~= "table" then
    invalid("the compiled Pokegear catalog carries no outbreak map bindings", {})
  end
  assert(type(outbreakMaps) == "table", "outbreak map bindings read above")
  local outbreakOrder = catalog.outbreakOrder
  if type(outbreakOrder) ~= "table" then
    invalid("the compiled Pokegear catalog carries no outbreak order", {})
  end
  assert(type(outbreakOrder) == "table", "outbreak order read above")
  if type(encounters.swarmOptions) ~= "function" then
    invalid("the encounter catalog answers no factual swarm options", {})
  end
  local orderCount = 0
  for key in pairs(outbreakOrder) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 then
      invalid("outbreak order must be a dense list", { key = tostring(key) })
    end
    orderCount = orderCount + 1
  end
  for index = 1, orderCount do
    if outbreakOrder[index] == nil then
      invalid("outbreak order must be a dense list", { index = index })
    end
  end
  local bindingsById = {}
  local previousMapId = nil
  for index, entry in ipairs(outbreakMaps) do
    if type(entry) ~= "table" then
      invalid("outbreak map binding " .. tostring(index) .. " must be a record", { index = index })
    end
    local mapId, mapSymbol, memberId, sectionEntry = entry.mapId, entry.mapSymbol, entry.memberId, entry.sectionEntry
    if
      type(mapId) ~= "number"
      or mapId % 1 ~= 0
      or mapId < 0
      or type(mapSymbol) ~= "string"
      or mapSymbol == ""
      or type(memberId) ~= "number"
      or memberId % 1 ~= 0
      or memberId < 0
      or memberId >= 255
      or type(sectionEntry) ~= "number"
      or sectionEntry % 1 ~= 0
      or sectionEntry < 0
    then
      invalid("outbreak map binding " .. tostring(index) .. " is malformed", { index = index })
    end
    if previousMapId ~= nil and mapId <= previousMapId then
      invalid("outbreak map bindings must be sorted and unique by map id", { mapId = mapId })
    end
    previousMapId = mapId
    local worldIndex = world.byId[mapId]
    local worldRecord = type(worldIndex) == "number" and world.maps[worldIndex] or nil
    if type(worldRecord) ~= "table" then
      invalid("outbreak map binding names a map missing from the world catalog", { mapId = mapId })
    end
    assert(type(worldRecord) == "table", "outbreak map binding resolves a world record")
    if worldRecord.symbol ~= mapSymbol or worldRecord.mapSectionNativeId ~= sectionEntry then
      invalid("outbreak map binding disagrees with the world catalog", {
        mapId = mapId,
        mapSymbol = mapSymbol,
        sectionEntry = sectionEntry,
      })
    end
    bindingsById[mapId] = {
      mapId = mapId,
      mapSymbol = mapSymbol,
      memberId = memberId,
      sectionEntry = sectionEntry,
    }
  end
  local memberOptions = {}
  local options = {}
  local seenOrderMapIds = {}
  for index, entry in ipairs(outbreakOrder) do
    if type(entry) ~= "table" then
      invalid("outbreak order record " .. tostring(index) .. " must be a record", { index = index })
    end
    for key in pairs(entry) do
      if key ~= "mapId" and key ~= "method" then
        invalid("outbreak order record " .. tostring(index) .. " has an unexpected key", { index = index })
      end
    end
    local mapId, family = entry.mapId, entry.method
    if type(mapId) ~= "number" or mapId % 1 ~= 0 or mapId < 0 then
      invalid("outbreak order record " .. tostring(index) .. " must name a map id", { index = index })
    end
    if family ~= "land" and family ~= "surf" and family ~= "fish" then
      invalid("outbreak order record " .. tostring(index) .. " must name a method category", {
        index = index,
        method = tostring(family),
      })
    end
    if seenOrderMapIds[mapId] then
      invalid("outbreak order repeats map id " .. tostring(mapId), { mapId = mapId })
    end
    seenOrderMapIds[mapId] = true
    local binding = bindingsById[mapId]
    if binding == nil then
      invalid("outbreak order references no outbreak map binding", { mapId = mapId })
    end
    assert(type(binding) == "table", "outbreak order reference resolves its map binding")
    local allMethods = memberOptions[binding.memberId]
    if allMethods == nil then
      local methods = encounters:swarmOptions(binding.memberId, self.versionId)
      if type(methods) ~= "table" then
        invalid("outbreak map binding returned no method list", { mapId = mapId, memberId = binding.memberId })
      end
      allMethods = {}
      for methodIndex, method in ipairs(methods) do
        assert(type(method) == "table", "swarm options return method records")
        if type(method.method) ~= "string" or type(method.species) ~= "string" or method.species == "" then
          invalid("outbreak map binding returned a malformed method record", {
            mapId = mapId,
            memberId = binding.memberId,
            methodIndex = methodIndex,
          })
        end
        allMethods[#allMethods + 1] = { method = method.method, species = method.species }
      end
      memberOptions[binding.memberId] = allMethods
    end
    local selectedMethods = {}
    for _, optionRecord in ipairs(allMethods) do
      local matches = false
      if family == "land" then
        matches = optionRecord.method == "land"
      elseif family == "surf" then
        matches = optionRecord.method == "surf"
      else
        matches = optionRecord.method == "old_rod"
          or optionRecord.method == "good_rod"
          or optionRecord.method == "super_rod"
      end
      if matches then
        selectedMethods[#selectedMethods + 1] = {
          method = optionRecord.method,
          species = optionRecord.species,
        }
      end
    end
    if family == "fish" and #selectedMethods > 1 then
      local species = selectedMethods[1].species
      for _, optionRecord in ipairs(selectedMethods) do
        if optionRecord.species ~= species then
          invalid("fishing outbreak options disagree on species", { mapId = mapId })
        end
      end
    end
    -- Every source-order entry keeps its index even when no replacement
    -- admits it: the daily seed indexes the full source table first
    -- (swarm.c::GetSwarmInfoFromRand), and only then does the selected
    -- entry's factual method list decide whether an event projects.
    options[#options + 1] = {
      mapId = binding.mapId,
      mapSymbol = binding.mapSymbol,
      memberId = binding.memberId,
      sectionEntry = binding.sectionEntry,
      methods = selectedMethods,
    }
  end
  self._outbreakOptions = options
  return options
end

-- The one authoritative daily outbreak projection: nil while the field
-- owner is inactive or the seed-selected entry projects no eligible
-- method, otherwise a detached selection indexing the full source
-- order by the shared saved outbreak seed (the stored daily rand;
-- swarm.c indexes its fixed table by rand % count before reading the
-- selected map). The returned species is that entry's resolved method
-- species -- the one name every consumer (field encounters and the
-- talk announcement alike) voices or admits. No random source is
-- drawn and no map data is loaded per step.
---@return { seed: integer, mapId: integer, mapSymbol: string, sectionEntry: integer, memberId: integer, species: string, methods: table<integer, { method: string, species: string }> }?
function FieldRuntime:currentOutbreak()
  local roamers = self.roamerState
  if type(roamers) ~= "table" or type(roamers.isSwarmActive) ~= "function" then
    return nil
  end
  if roamers:isSwarmActive() ~= true then
    return nil
  end
  local gear = self.pokegearState
  if type(gear) ~= "table" or type(gear.readDailyIdentity) ~= "function" then
    return nil
  end
  local identity = gear:readDailyIdentity()
  if type(identity) ~= "table" or type(identity.outbreakSeed) ~= "number" then
    return nil
  end
  local seed = identity.outbreakSeed
  assert(type(seed) == "number" and seed % 1 == 0 and seed >= 0, "the shared outbreak seed stays unsigned")
  local options = self:_ensureOutbreakOptions()
  if options == nil or #options == 0 then
    return nil
  end
  local selected = options[(seed % #options) + 1]
  if #selected.methods == 0 then
    return nil
  end
  local methods = {}
  for index, method in ipairs(selected.methods) do
    methods[index] = { method = method.method, species = method.species }
  end
  return {
    seed = seed,
    mapId = selected.mapId,
    mapSymbol = selected.mapSymbol,
    sectionEntry = selected.sectionEntry,
    memberId = selected.memberId,
    species = methods[1].species,
    methods = methods,
  }
end

-- The talk broadcast's candidate maps for one region
-- (pokemon_talk.c sampling): every compiled talk map in the region
-- contributes its landmark section and factual species list from the
-- encounter catalog, split by the live dex caught facts. Routes 47
-- and 48 join only when the caller allows them behind their flypoint.
-- A map whose factual species list is empty cannot be sampled (the
-- source draws modulo its count), so it contributes no candidate;
-- compiled catalogs name none -- the rom-layer broadcast conformance
-- suite proves every compiled talk map yields at least one species.
---@param regionName string "johto" or "kanto"
---@param includeRoutes4748 boolean
---@return table<integer, { section: integer, species: table<integer, string>, uncaught: table<integer, string> }>
function FieldRuntime:radioTalkMaps(regionName, includeRoutes4748)
  assert(regionName == "johto" or regionName == "kanto", "talk candidates name a native region")
  local catalog = self.pokegearCatalog
  local encounters = self._encounterCatalog
  local dex = self.dexKnowledge
  assert(type(catalog) == "table" and type(catalog.talkMaps) == "table", "the pokegear catalog carries talk maps")
  assert(
    type(encounters) == "table" and type(encounters.talkSpecies) == "function",
    "the encounter catalog answers talk species"
  )
  assert(type(dex) == "table" and type(dex.isCaught) == "function", "the dex knowledge answers caught facts")
  local wanted = regionName:upper()
  local out = {}
  for _, entry in ipairs(catalog.talkMaps) do
    if entry.region == wanted then
      local gated = entry.mapSymbol == "MAP_ROUTE_47" or entry.mapSymbol == "MAP_ROUTE_48"
      if not gated or includeRoutes4748 == true then
        local species = encounters:talkSpecies(entry.memberId, self.versionId)
        if #species > 0 then
          local uncaught = {}
          for _, key in ipairs(species) do
            if dex:isCaught(key) ~= true then
              uncaught[#uncaught + 1] = key
            end
          end
          out[#out + 1] = { section = entry.sectionEntry, species = species, uncaught = uncaught }
        end
      end
    end
  end
  return out
end

-- Whether one field method admits the swarm: the outbreak-active flag
-- stays with the encounter owner while the selected event is the same
-- shared daily projection the broadcast announces, the current map/member
-- matches the selected map binding, and the selected method family admits
-- this caller's replacement (land, surf, or the requested rod). Special
-- encounter modes stay isolated by their callers.
---@param method string selected field replacement method (land, surf, or rod key)
---@return boolean
function FieldRuntime:_stepSwarmActive(method)
  local event = self:currentOutbreak()
  if event == nil then
    return false
  end
  local session = self.session
  local currentMap = type(session) == "table" and session.currentMap or self.runtimeMap
  if type(currentMap) ~= "table" or currentMap.mapId ~= event.mapId then
    return false
  end
  local fieldData = currentMap.fieldData
  if type(fieldData) ~= "table" or fieldData.wildEncounterMemberId ~= event.memberId then
    return false
  end
  if type(method) ~= "string" then
    return false
  end
  for _, option in ipairs(event.methods) do
    if option.method == method then
      return true
    end
  end
  return false
end

-- The retail field-poison cue message behind one cured mon, resolved
-- through the live message pipeline (never copied text): the nickname
-- rides buffer slot 0 exactly like the BufferPartyMonNick binding the
-- native script leaves behind (STRVAR_1 names the first string buffer).
local POISON_CURE_MESSAGE = "msg.hgss.0040.00053"

-- Notes one processed committed step on the poison counter and runs the
-- damage tick every fourth step: HP drains through the staged mon
-- service, the poison jingle and HBlank wobble fire, and a cure outcome
-- opens its nickname message chain. Returns the tick outcome ("survive"
-- claims the step), or nil when no tick ran. Inert without a poison
-- counter or a mon service; the headless seams that omit either keep
-- their old boundary.
---@return string? the tick outcome kind, nil without a tick
function FieldRuntime:_tickFieldPoison()
  local poison = self.fieldPoison
  local mons = self.monService
  if poison == nil or mons == nil then
    return nil
  end
  if not poison:noteStep() then
    return nil
  end
  local count = mons:partyCount()
  if type(count) ~= "number" or count < 1 then
    return nil
  end
  local records = {}
  for slot = 0, count - 1 do
    records[#records + 1] = mons:partyMon(slot)
  end
  local outcome = FieldPoison.tickParty(records)
  if outcome.kind == "none" then
    return nil
  end
  local updates = {}
  for slot, update in pairs(outcome.updates) do
    local staged = copyPoisonRecord(records[slot + 1])
    assert(type(staged) == "table", "poison staging requires the live mon record")
    local condition = assert(staged.condition, "poison staging requires the live condition")
    condition.currentHp = update.currentHp
    if update.cured then
      condition.effects = update.effects
      staged.friendship = update.friendship
      staged.mood = update.mood
    end
    updates[#updates + 1] = { slot = slot, mon = staged }
  end
  local preparation, reason = mons:preparePartyChanges(mons:partyRevision(), updates)
  if preparation == nil then
    error("field poison party staging went stale: " .. tostring(reason), 0)
  end
  preparation.publish()
  if self.audio ~= nil then
    self.audio:play("SEQ_SE_DP_DOKU2")
  end
  -- The HBlank wobble fires for both damage and survive ticks, matching
  -- the native DoPoisonEffect call on either ApplyPoisonStep outcome. The
  -- effect owner is optional in headless seams that never composed it.
  local effect = self.poisonEffect
  if effect ~= nil then
    effect:start()
  end
  if outcome.kind == "survive" then
    self:_beginPoisonCureMessages(outcome)
  end
  return outcome.kind
end

-- Notes one processed committed step on the walking-friendship counter
-- and runs the whole-party tick every 128th step through the mon
-- service, matching the native per-step update order (after repel and
-- bike handling, before encounter resolution). Inert without a counter
-- or a mon service; the headless seams that omit either keep their old
-- boundary.
function FieldRuntime:_tickWalkingFriendship()
  local counter = self.fieldFriendship
  local mons = self.monService
  if counter == nil or mons == nil then
    return
  end
  if not counter:noteStep() then
    return
  end
  mons:applyWalkingFriendship(mons:currentMapSection())
end

-- Opens the cure message chain behind a survive tick: one nickname
-- message per cured mon, in slot order, through the session dialogue.
-- The modal gate pauses steps and encounters until every message
-- dismisses, matching the native script claim on the step.
---@param outcome { kind: string, updates: table<integer, table<string, unknown>> }
function FieldRuntime:_beginPoisonCureMessages(outcome)
  local slots = {}
  for slot, update in pairs(outcome.updates) do
    if update.cured then
      slots[#slots + 1] = slot
    end
  end
  table.sort(slots)
  if #slots == 0 then
    return
  end
  self.poisonCure = { slots = slots, index = 1 }
  self:_openPoisonCureMessage()
end

-- Opens the pending cure message at the chain head. The completion
-- callback advances the chain, so sequential cures never overlap.
function FieldRuntime:_openPoisonCureMessage()
  local pending = assert(self.poisonCure, "poison cure chain requires its pending slots")
  local slot = assert(pending.slots[pending.index], "poison cure chain requires its head slot")
  local host = assert(self.scripts and self.scripts.dialogueHost, "poison cure messages require the dialogue host")
  local message = host:resolveMessage(POISON_CURE_MESSAGE, {}, { [0] = { text = "party_nickname", position = slot } })
  local dialogue = assert(self.session and self.session.dialogue, "poison cure messages require the field dialogue")
  -- The cure box is the ordinary NPCMsg field box: it carries the
  -- player-selected window frame like every script-owned message. Without
  -- it the renderer draws only the content-background fill with no frame
  -- tiles (the unstyled box). The host mirrors the same live option, but
  -- the runtime-owned chain reads the authoritative player options.
  local frameIndex = self.playerData and self.playerData.options and self.playerData.options.textFrame or nil
  local handle = dialogue:open({
    id = "field-poison-cure",
    message = message,
    allowCancel = false,
    frameIndex = frameIndex,
  })
  handle:onComplete(function()
    self:_advancePoisonCureMessages()
  end)
end

-- Advances the cure chain past one dismissed message: the next cured mon
-- announces itself, and after the last one the chain clears. A wipe needs
-- no recovery here on top of the cure: damage floors every drained mon at
-- 1 HP, so a survive tick always leaves the party conscious.
function FieldRuntime:_advancePoisonCureMessages()
  local pending = self.poisonCure
  if pending == nil then
    return
  end
  pending.index = pending.index + 1
  if pending.index <= #pending.slots then
    self:_openPoisonCureMessage()
    return
  end
  self.poisonCure = nil
end

-- The committed-step encounter boundary, once per fixed tick: at most one
-- fresh unclaimed completed step is considered, after that step's warp,
-- coordinate-script, and map-boundary arbitration already ran inside the
-- session tick. Guarded steps are marked handled by consumption and never
-- become delayed encounters. A prepared encounter is held for an explicit
-- launch in headless composition; a presented field admits it to the
-- launch path on the same tick. Inert without a composed encounter service.
function FieldRuntime:_consumeCommittedStep()
  local session = self.session
  if self._encounters == nil or session == nil or self.player == nil then
    return
  end
  if session.takeCommittedStep == nil then
    return
  end
  -- Biked steps count as they start, whichever owner later claims them.
  self:_countBikedSteps()
  local step = session:takeCommittedStep()
  if step == nil then
    return
  end
  -- The one Aprijuice step feed: every surfaced committed step advances
  -- the mixer exactly once, before the poison tick like the source step
  -- processing. The step is already claimed by consumption, so a later
  -- guard return can never count it twice or drop it.
  if self.martService ~= nil then
    self.martService:noteAprijuiceSteps(1)
  end
  if self.battleCoordinator:hasBattleWork() or self.pendingEncounterId ~= nil then
    return
  end
  if session.mapEntryController:isActive() or session.dialogue:isModal() then
    return
  end
  local overworld = self.overworld
  if overworld ~= nil then
    local presentPhase = overworld:phase()
    if presentPhase ~= "present" then
      return
    end
  end
  -- Field poison ticks on every processed committed step before the
  -- encounter boundary, matching the native per-step update order. A cure
  -- flow claims the step: like a claimed warp or script, it never becomes
  -- a delayed encounter.
  if self:_tickFieldPoison() == "survive" then
    return
  end
  -- The native visit step counter advances on every committed step
  -- inside a live visit, ahead of the Day Care feed and the repel wear-off
  -- claim: the visit counts the step even when another owner claims it.
  -- A spent final ball claims the step for the native balls-out close
  -- (FieldSystem_UpdateSafari) before any Day Care, repel, or encounter
  -- work, and never queues a second close while one is already scheduled
  -- through the receipt warp slot or this fallback.
  if self.safariZone ~= nil and self.safariZone:isActive() then
    self.safariZone:noteSteps(1)
    if self.safariZone:safariBalls() == 0 then
      if
        self._safariBallsOutQueued ~= true
        and self._pendingSafariWarpScript == nil
        and self._pendingSafariExitScript == nil
      then
        local scheduler = assert(
          self.scripts ~= nil and self.scripts.scheduler or nil,
          "the safari balls-out close requires the script scheduler"
        )
        local composed = scheduler:resolveComposition("common.safari_balls_out")
        assert(composed ~= nil, "the safari balls-out closing script resolves")
        -- The closing script locks the field, so it owns the
        -- foreground like the native scene script; while another
        -- foreground environment owns the field the next committed
        -- step retries instead of queueing a second close.
        if scheduler:foregroundEnvironmentId() == nil then
          scheduler:createForeground(composed, nil, self.session.tick)
          self._safariBallsOutQueued = true
        end
      end
      return
    end
  end
  -- The one Day Care step feed: every occupied parent advances its stored step
  -- counter once for this committed, unclaimed walking step, after the poison
  -- and Safari updates and before any repel or encounter attempt. Loaded steps
  -- never reached this seam, so this is the whole counter.
  if self.daycare ~= nil then
    if self.daycare:noteCommittedStep() then
      self:_claimEggHatchStep()
      return
    end
  end
  local map = session.currentMap --[[@as table<string, unknown>]]
  local method = self:_stepEncounterMethod(map, self.player)
  -- One repel tick per committed step that reaches method resolution,
  -- matching the native per-step update: the encounter check below reads
  -- the post-decrement counter. The step that spends the last repel step
  -- claims the step with the source wear-off scene instead of attempting.
  local repelSteps, woreOff = self:_consumeRepelStep()
  if woreOff then
    self:_claimRepelWoreOff()
    return
  end
  self:_raiseBikeShopCall()
  self:_tickWalkingFriendship()
  if method == nil then
    -- Steps outside encounter tiles never attempt, but they still count
    -- toward the entry grace.
    self._encounters:noteStep()
    return
  end
  -- The service resolves encounter tables by table member, never by map
  -- identity: the compiled map carries its source table member for
  -- exactly this lookup. The attempt also names the native movement-roll
  -- facts: the avatar pace behind the committed step and whether the
  -- arrival tile is very tall grass. Deterrence, held-item, gender, and
  -- nature facts ride the live party lead; repel and friendship ride the
  -- first alive mon; the weather names snow for the ability stage.
  local fieldData = map.fieldData --[[@as table<string, unknown>]]
  local memberId = fieldData ~= nil and fieldData.wildEncounterMemberId or nil
  assert(
    type(memberId) == "number" and memberId % 1 == 0,
    "committed steps resolve their map's wild encounter table member"
  )
  -- Maps without an encounter bank never roll: the native step check
  -- sits behind the map-level wild-encounter gate, so the ENCDATA_NA
  -- sentinel counts grace without consulting any table. A live
  -- safari visit is the exception: its slots come from the visit's
  -- active area, never from a map encounter bank.
  local safariActive = self.safariZone ~= nil and self.safariZone:isActive()
  local contestHunt = not safariActive and self:_liveContestHunt()
  if memberId == 255 and not safariActive and not contestHunt then
    self._encounters:noteStep()
    return
  end
  -- Inside contest custody without a live hunt (pending choice,
  -- spent balls, judging) no ordinary encounter admits: the hunt
  -- context owns every step outcome until restoration.
  if self:_contestHuntContext() and not contestHunt and not safariActive then
    return
  end
  local arrival = self:arrivalBehavior(map, self.player)
  local leadFacts = self:_encounterLeadFacts()
  -- The source roamer gate meets the roaming slots standing on the player's
  -- map after the tile rolls: the service owns the gate's draws from the
  -- same stream, so the world generator advances in source order (tile
  -- opportunity, then roamer gate, then ordinary slot). The attempt names
  -- the resolved land or water method with the raw map identity for the
  -- gate; a selected roamer replaces the ordinary table encounter with its
  -- borrowed identity, and a repel-suppressed roamer ends the attempt.
  local rawMapId = map.mapId --[[@as integer]]
  local swarmMethod = method == "surf" and "surf" or "land"
  local modifiers = {
    radio = self:_currentRadioEffect(),
    swarm = self:_stepSwarmActive(swarmMethod),
    alph = self:_alphEncounterFacts(map.mapSymbol --[[@as string]]),
    locomotion = self:_stepLocomotion(),
    veryTallGrass = arrival ~= nil and MetatileBehavior.isVeryTallGrass(arrival) or false,
    facing = self.player.facing,
    repel = repelSteps > 0,
    repelSteps = repelSteps,
    flute = self:_encounterFlute(),
    leadAbility = leadFacts.leadAbility,
    leadNature = leadFacts.leadNature,
    leadGender = leadFacts.leadGender,
    followActive = self:_isFollowActive(leadFacts.firstAlive ~= nil),
    roamerMapId = rawMapId,
  }
  -- Inside a live safari visit the attempt reads the visit's own
  -- slots for the area cell the player stands in and the source
  -- time band; ordinary map tables, radio, swarm, and Alph facts
  -- never reach a safari roll.
  local attemptMethod = method
  if safariActive then
    modifiers.safari = {
      slots = self.safariZone:encounterSlots(
        self.safariZone:areaIndexAt(self.player.fieldX, self.player.fieldZ),
        method == "surf" and "surf" or "land",
        self:_encounterTimeOfDay()
      ),
      tileMethod = method,
    }
    attemptMethod = "safari"
  elseif contestHunt then
    -- Inside a live contest hunt the attempt reads the session's own
    -- source slots under the contest method; ordinary land, swarm,
    -- radio, and roamer facts never reach a contest roll.
    local contest = self.bugContest --[[@as table<string, unknown>]]
    -- The march/lullaby rate effect still stages on contest steps
    -- (the native movement-rate roll reads the live music); only the
    -- species replacements never reach contest slots, and swarm
    -- species updates likewise do not apply.
    modifiers.swarm = false
    modifiers.bugContest = {
      slots = contest:encounterSlots(),
      tileMethod = method == "surf" and "surf" or "grass",
    }
    attemptMethod = "bug_contest"
  end
  local result = self:attemptEncounter({
    eventId = session.tick,
    mapId = memberId,
    method = attemptMethod,
    movement = "step",
    modifiers = modifiers,
    lead = leadFacts.lead,
    firstAlive = leadFacts.firstAlive,
    environment = { weather = self:_encounterWeather(map) },
    timeOfDay = self:_encounterTimeOfDay(),
    playerProfile = self.playerData.profile,
  })
  if result == nil or result.kind ~= "prepared" or result.encounter == nil then
    return
  end
  if not self.battleCoordinator:hasPresentationFactory() then
    return
  end
  local roamerKey = result.roamerKey
  if type(result.encounter) == "table" and result.encounter.roamerKey ~= nil then
    roamerKey = result.encounter.roamerKey
  end
  if roamerKey ~= nil then
    assert(type(roamerKey) == "string", "roamer encounters name their record key")
  end
  self:_admitStepEncounter(result.encounter --[[@as table<string, unknown>]], method, roamerKey)
end

-- The committed step that completes an egg's last cycle claims the step: the
-- hatch statistic and its source score event publish once, the standard hatch
-- scene takes the field, and no later step effect -- repel, friendship or a
-- delayed encounter -- runs for this step. The Day Care owner already
-- converted the egg in the publication that advanced the cycle. The standard
-- script identity is std_hatch_egg 2021 (include/constants/std_script.h) as the
-- compiled corpus names it.
function FieldRuntime:_claimEggHatchStep()
  local stats = assert(self.gameStats, "the hatch claim requires the statistics owner")
  local prepared = stats:prepareChanges({ observations = { { kind = "egg_hatched" } } })
  prepared.publish()
  local session = assert(self.session, "the hatch claim requires the field session")
  local client = assert(self.scripts and self.scripts.client, "the hatch claim requires the script client")
  local instanceId = client:startSceneScript("common.hatch_egg", session.tick + 1)
  assert(instanceId ~= nil, "the hatch claim starts the source hatch scene")
end

-- The hatch claim's teardown: while the standard hatch scene owns the field
-- the claim stays live, and once that scene ends -- normally, by failure, or
-- because an interruption cancelled its environment before the care task ever
-- ran -- the receipt publishes exactly once and the claim releases. The
-- converted mon and the spent statistic are already committed, so no path may
-- leave the record half-hatched or the field unsavable.
function FieldRuntime:_settleEggHatchClaim()
  local daycare = self.daycare
  if daycare == nil then
    return
  end
  if daycare:activeHatch() == nil then
    return
  end
  local scheduler = self.scripts and self.scripts.scheduler
  if scheduler ~= nil and scheduler:foregroundScriptId() == "common.hatch_egg" then
    return
  end
  daycare:finishHatch()
  daycare:releaseHatch()
end

-- The launch details that identify one prepared wild encounter to the
-- battle host: the prepared identity rides the details so the single
-- scenario construction consumes it, never rerolls it.
---@param encounter table<string, unknown> prepared encounter carrying its mon
---@return table<string, unknown> wild launch details
function FieldRuntime:wildLaunchDetails(encounter)
  local mons = encounter.mons --[[@as table<integer, unknown>]]
  assert(type(mons) == "table" and type(mons[1]) == "table", "prepared encounters carry their mon")
  local first = mons[1] --[[@as table<string, unknown>]]
  local mon = assert(first.mon, "prepared encounters carry their mon record") --[[@as table<string, unknown>]]
  assert(type(mon.species) == "string" and mon.species ~= "", "prepared encounters name their species")
  -- Full records derive level from experience rather than storing it, so
  -- derive the launch level the same way the kernel does. The request
  -- validation below still pins it to 1..100.
  local level = mon.level
  if type(level) ~= "number" then
    local catalog = assert(self.monCatalog, "step launches resolve their foe level through the mon catalog")
    local Experience = require("libs.mons.src.gen4.Experience")
    local speciesRecord = catalog:species(mon.species --[[@as string]])
    assert(type(speciesRecord.growthCurve) == "string", "species records name their growth curve")
    assert(type(mon.experience) == "number", "prepared encounters without a level carry their experience")
    level = Experience.level(
      catalog:growthCurve(speciesRecord.growthCurve --[[@as string]]),
      mon.experience --[[@as integer]]
    )
  end
  assert(
    type(level) == "number" and level % 1 == 0 and level >= 1 and level <= 100,
    "prepared encounters carry their level in 1..100"
  )
  return {
    -- The prepared record rides along so admission pre-seeding resolves
    -- the foe cry bank before the send-out cry voices it; the scenario
    -- still consumes the pending encounter itself, never this copy.
    mon = mon,
    species = mon.species,
    level = level,
    attemptId = encounter.id,
    environment = encounter.environment,
  }
end

-- Runs one field-move encounter attempt (Rock Smash, Headbutt, Sweet Scent)
-- over the active map's encounter table member. Field-move attempts are not
-- steps: they consult their tables without advancing any step counter or
-- arming repel. The live party lead still rides along for deterrence,
-- slot-level, held-item, and generation effects.
---@param method string rock_smash, headbutt, grass, or surf
---@param modifiers table<string, unknown> method modifiers (headbutt slots, sweetScent)
---@return table<string, unknown>? attempt result
function FieldRuntime:attemptFieldMoveEncounter(method, modifiers)
  local session = assert(self.session, "field-move encounters require the field session")
  local map = session.currentMap --[[@as table<string, unknown>]]
  local fieldData = map.fieldData --[[@as table<string, unknown>]]
  local memberId = fieldData.wildEncounterMemberId
  assert(type(memberId) == "number" and memberId % 1 == 0, "field-move encounters resolve their map's table member")
  local staged = { radio = "none", repel = false }
  for key, value in pairs(modifiers) do
    staged[key] = value
  end
  -- Field-move generation on a gated Alph map carries the Alph facts
  -- like the step path (the service suppresses unsolved Unown slots
  -- and chooses unlocked forms); safari visits keep their own slots
  -- and no Alph state.
  if staged.safari == nil and staged.alph == nil then
    staged.alph = self:_alphEncounterFacts(map.mapSymbol --[[@as string]])
  end
  local leadFacts = self:_encounterLeadFacts()
  staged.leadAbility = staged.leadAbility or leadFacts.leadAbility
  staged.leadNature = staged.leadNature or leadFacts.leadNature
  staged.leadGender = staged.leadGender or leadFacts.leadGender
  return self:attemptEncounter({
    eventId = session.tick,
    mapId = memberId,
    method = method,
    movement = "field_move",
    modifiers = staged,
    lead = leadFacts.lead,
    environment = { weather = self:_encounterWeather(map) },
    timeOfDay = self:_encounterTimeOfDay(),
    playerProfile = self.playerData.profile,
  })
end

-- The Sweet Scent encounter roll: the standing tile's step-encounter method
-- (land or surf), nothing where the tile carries none. The scent always
-- draws an encounter from a table with a rate. Unlike rock smash and
-- headbutt, the scripted check applies the live swarm and radio-sound
-- replacements, matching the native land/surf generation paths. The forced
-- land/surf check includes the same roamer gate (no rate roll, no repel).
-- Honey alone carries the pre-draw step gate (the native Honey task
-- consults CanGenerateStepEncounter first); the move rolls and only
-- then suppresses.
---@param honey boolean? true when the Honey item scented, false for the move
---@return table<string, unknown>? attempt result, nil when the tile allows no encounter
function FieldRuntime:attemptSweetScentEncounter(honey)
  local session = assert(self.session, "sweet scent requires the field session")
  local method = self:_stepEncounterMethod(session.currentMap, assert(self.player, "sweet scent requires the player"))
  if method == nil then
    return nil
  end
  local map = session.currentMap --[[@as table<string, unknown>]]
  -- Inside a safari visit the scent routes to the native safari
  -- generation (FieldSystem_PerformSweetScentEncounterCheck reads the
  -- safari system flag): the visit's area slots for the standing
  -- tile, no swarm or radio replacement, suppression exempt.
  if self.safariZone ~= nil and self.safariZone:isActive() then
    local tileMethod = method == "surf" and "surf" or "grass"
    return self:attemptFieldMoveEncounter("safari", {
      sweetScent = true,
      radio = "none",
      swarm = false,
      safari = {
        slots = self.safariZone:encounterSlots(
          self.safariZone:areaIndexAt(self.player.fieldX, self.player.fieldZ),
          tileMethod == "surf" and "surf" or "land",
          self:_encounterTimeOfDay()
        ),
        tileMethod = tileMethod,
      },
    })
  end
  if self:_contestHuntContext() then
    if not self:_liveContestHunt() then
      return nil
    end
    local contest = self.bugContest --[[@as table<string, unknown>]]
    return self:attemptFieldMoveEncounter("bug_contest", {
      sweetScent = true,
      radio = "none",
      swarm = false,
      bugContest = {
        slots = contest:encounterSlots(),
        tileMethod = method == "surf" and "surf" or "grass",
      },
    })
  end
  local swarmMethod = method == "surf" and "surf" or "land"
  return self:attemptFieldMoveEncounter(method, {
    sweetScent = true,
    honey = honey == true,
    radio = self:_currentRadioEffect(),
    swarm = self:_stepSwarmActive(swarmMethod),
    alph = self:_alphEncounterFacts(map.mapSymbol --[[@as string]]),
    roamerMapId = map.mapId,
  })
end

-- The fishing rod's encounter check (FieldSystem_PerformFishEncounterCheck),
-- rolled when the line is cast: the rod's own table and rate, the lead's
-- ability, the follower's friendship bite bonus, and the night and swarm
-- rod replacements. Fishing never consults Repel. A map without an
-- encounter bank never bites.
---@param rodKey "old_rod"|"good_rod"|"super_rod"
---@return table<string, unknown>? attempt result, nil on a map without encounters
function FieldRuntime:attemptFishingEncounter(rodKey)
  local session = assert(self.session, "fishing requires the field session")
  local map = session.currentMap --[[@as table<string, unknown>]]
  local memberId = (map.fieldData --[[@as table<string, unknown>]]).wildEncounterMemberId
  assert(type(memberId) == "number" and memberId % 1 == 0, "fishing resolves its map's table member")
  local safariActive = self.safariZone ~= nil and self.safariZone:isActive()
  if memberId == 255 and not safariActive then
    return nil
  end
  local leadFacts = self:_encounterLeadFacts()
  local modifiers = {
    rod = rodKey,
    radio = "none",
    repel = false,
    swarm = not safariActive and self:_stepSwarmActive(rodKey),
    leadAbility = leadFacts.leadAbility,
    leadNature = leadFacts.leadNature,
    leadGender = leadFacts.leadGender,
    followActive = self:_isFollowActive(leadFacts.firstAlive ~= nil),
  }
  -- Fishing on a gated Alph map carries the Alph facts like the
  -- step path; safari bites keep their own slots and no Alph state.
  if not safariActive then
    modifiers.alph = self:_alphEncounterFacts(map.mapSymbol --[[@as string]])
  end
  local method = "fish"
  if safariActive then
    -- A safari bite reads the rod method's slots from the visit's
    -- active area, exactly like the native fishing generation.
    local safariMethod = rodKey == "good_rod" and "goodRod" or rodKey == "super_rod" and "superRod" or "oldRod"
    modifiers.safari = {
      slots = self.safariZone:encounterSlots(
        self.safariZone:areaIndexAt(self.player.fieldX, self.player.fieldZ),
        safariMethod,
        self:_encounterTimeOfDay()
      ),
      tileMethod = "fish",
    }
    method = "safari"
  end
  return self:attemptEncounter({
    eventId = session.tick,
    mapId = memberId,
    method = method,
    movement = "fish",
    modifiers = modifiers,
    lead = leadFacts.lead,
    firstAlive = leadFacts.firstAlive,
    environment = { weather = self:_encounterWeather(map) },
    timeOfDay = self:_encounterTimeOfDay(),
    playerProfile = self.playerData.profile,
  })
end

-- The facts the fishing bite reads (fishing.c): whether the follower is
-- active (a follower put away for a bike ride still is), whether the
-- player surfs, and the first alive mon's friendship and mood, the mon the
-- follower's mood belongs to.
---@return { followerActive: boolean, surfing: boolean, friendship: integer, mood: integer }
function FieldRuntime:fishingBiteFacts()
  local firstAlive = self:_encounterLeadFacts().firstAlive
  local facts = {
    followerActive = self:_isFollowActive(firstAlive ~= nil),
    surfing = self:_isSurfing(),
    friendship = 0,
    mood = 0,
  }
  if firstAlive ~= nil then
    facts.friendship = assert(firstAlive.friendship, "party mons carry their friendship")
    facts.mood = assert(firstAlive.mood, "party mons carry their mood")
  end
  return facts
end

-- Admits one prepared step encounter to the presented launch path on its
-- own committed tick. An explicit cancellation still discards it under the
-- existing policy.
---@param encounter table<string, unknown> prepared encounter carrying its mon
---@param method string encounter method for the arrival tile
---@param roamerKey string? the standing roaming record a roamer launch borrowed
function FieldRuntime:_admitStepEncounter(encounter, method, roamerKey)
  local details = self:wildLaunchDetails(encounter)
  -- A step encounter inside a live safari visit launches as a
  -- safari-mode battle admitted by the visit owner before anything
  -- irreversible happens.
  if self.safariZone ~= nil and self.safariZone:isActive() then
    details.captureContext = self.safariZone:admitBattle()
  else
    -- A contest-prepared encounter freezes the admitted session
    -- context and a detached held-catch snapshot into the launch
    -- payload; ordinary admissions carry no contest context.
    local contestContext, contestHeld = self:_contestPreparedAdmission(encounter, encounter.id)
    if contestContext ~= nil then
      details.captureContext = contestContext
      if contestHeld ~= nil then
        details.contestHeldMon = contestHeld
      end
    end
  end
  local launchId = self.battleCoordinator:nextLaunchIdentity("wild")
  local request = { id = launchId, kind = "wild", payload = details }
  if roamerKey ~= nil then
    request.roamer = self:_roamerBattleSpec(roamerKey)
    request.roamerBattle = true
  end
  self.battleCoordinator:clearReceipt()
  self.battleCoordinator:launchPresentedBattle(launchId, request, method)
end

-- The staged roamer settlement identity behind one roaming wild launch: the
-- record the encounter borrowed, its revision at launch, and the route the
-- battle opens on. The battle owns the outcome and the settled battle health;
-- the source relocates the slot in its own post-battle step, so the delta the
-- battle stages keeps the route the player met it on.
---@param roamerKey string the borrowed roaming record
---@return table<string, unknown> roamer settlement spec for the battle commit
function FieldRuntime:_roamerBattleSpec(roamerKey)
  local roamers = assert(self.roamerState, "roaming launches name their owner")
  local borrowed = roamers:prepareEncounter(roamerKey)
  local revision = assert(borrowed.revision, "roamer records carry their revision")
  assert(type(revision) == "number", "roamer revisions are numbers")
  return {
    owner = roamers,
    key = roamerKey,
    expectedRevision = revision,
    details = { location = borrowed.location },
  }
end

-- The frozen field civil time: the persisted PokegearCalendar
-- checkpoint, copied, or the live sample while no checkpoint exists
-- yet (the retail SysInfo RTC initialization copies the live RTC,
-- and the first field observation commits the same sample). This is
-- the clock behind Field_GetTimeOfDay/Hour/Day/Month in the source:
-- it advances only through the gated field observation, so after a
-- device sleep/wake jump it keeps the pre-sleep time until that
-- observation runs, exactly like the retail checkpoint. Live readers
-- (lighting, banded props, wild encounter slots, berry pots, phone
-- call facts) keep sampling the host clock directly.
---@return LocalCivilTime
function FieldRuntime:fieldCivilTime()
  local state = self.pokegearState
  if type(state) == "table" and type(state.readCalendar) == "function" then
    local ok, calendar = pcall(function()
      return state:readCalendar()
    end)
    if ok and type(calendar) == "table" and type(calendar.checkpoint) == "table" then
      local checkpoint = calendar.checkpoint
      return {
        year = checkpoint.year,
        month = checkpoint.month,
        day = checkpoint.day,
        hour = checkpoint.hour,
        minute = checkpoint.minute,
        second = checkpoint.second,
      }
    end
  end
  return self.localClock:nowLocal()
end

-- The encounter time of day behind step attempts and evolution gating:
-- the encounter tables carry morning, day, and night slots, so the
-- source band folds evening into day beside morning and day. Noon
-- acceptance clocks read day. The result is one of the strings morning,
-- day, or night. Battle composition reads this public operation frozen
-- at launch; it never polls the live clock after return. Battle
-- composition instead reads battleTimeOfDay, the frozen field band.
---@return string
function FieldRuntime:encounterTimeOfDay()
  return self:_encounterTimeOfDay()
end

---@param hour number
---@return string
local function encounterBandForHour(hour)
  local hourInt = math.floor(hour)
  if hourInt >= 4 and hourInt < 10 then
    return "morning"
  end
  if hourInt >= 20 or hourInt < 4 then
    return "night"
  end
  return "day"
end

-- The encounter time of day behind step attempts: the encounter tables
-- carry morning, day, and night slots, so the source band folds evening
-- into day beside morning and day. Noon acceptance clocks read day. The
-- result is one of the strings morning, day, or night.
---@return string
function FieldRuntime:_encounterTimeOfDay()
  local hour = 12
  if self.localClock ~= nil then
    local okClock, now = pcall(function()
      return self.localClock:nowLocal()
    end)
    if okClock and type(now) == "table" and type(now.hour) == "number" then
      hour = now.hour
    end
  end
  return encounterBandForHour(hour)
end

-- The frozen battle-launch time of day (the retail BattleSetup capture
-- from Field_GetTimeOfDay): the encounter band folded from the frozen
-- field hour, sampled once at launch by its consumers and never
-- re-polled. Noon is the unreadable-clock default, as for encounters.
---@return string
function FieldRuntime:battleTimeOfDay()
  local hour = 12
  local okClock, now = pcall(function()
    return self:fieldCivilTime()
  end)
  if okClock and type(now) == "table" and type(now.hour) == "number" then
    hour = now.hour
  end
  return encounterBandForHour(hour)
end

---@param map table<string, unknown>?
---@param player table<string, unknown>?
---@return integer? standing metatile behavior when readable, nil otherwise
function FieldRuntime:arrivalBehavior(map, player)
  if type(map) ~= "table" or type(player) ~= "table" or map.collision == nil then
    return nil
  end
  local ok, localX, localZ = pcall(FieldCoordinates.fieldToLocal, map, player.fieldX, player.fieldZ)
  if not ok then
    return nil
  end
  local collision = map.collision --[[@as table<string, unknown>]]
  local contains = collision.containsLocal
  if type(contains) ~= "function" then
    return nil
  end
  if not collision:containsLocal(localX, localZ) then
    return nil
  end
  return collision:getLocal(localX, localZ).behavior
end

---@param map table<string, unknown>
---@param player table<string, unknown>
---@return string? encounter method for the arrival tile, when one applies
function FieldRuntime:_stepEncounterMethod(map, player)
  local behavior = self:arrivalBehavior(map, player)
  if behavior == nil then
    return nil
  end
  if self:_isSurfing() then
    if self:_isSurfEncounterWater(behavior) then
      return "surf"
    end
    return nil
  end
  if self:_isSurfEncounterWater(behavior) then
    return nil
  end
  if MetatileBehavior.canGenerateWalkingEncounters(behavior) then
    return "grass"
  end
  return nil
end

-- Whether one arrival behavior carries surf encounters: the river and sea
-- tiles plus the two further source encounter-water behaviors (pokeheartgold
-- FieldSystem_GetTileEncounterTypeAndRate). Surfable water without the
-- encounter type never encounters, and water on foot never reads the grass
-- tables.
---@param behavior integer? arrival metatile behavior under inspection
---@return boolean true for surf-encounter water
function FieldRuntime:_isSurfEncounterWater(behavior)
  return behavior == MetatileBehavior.BEHAVIOR.RIVER_WATER
    or behavior == MetatileBehavior.BEHAVIOR.SEA_WATER
    or behavior == 18
    or behavior == 42
end

-- The avatar pace behind one committed-step encounter attempt: the native
-- movement roll paces surfing, cycling, and running above walking, so the
-- attempt facts name the durable avatar state and the completed step's
-- semantic speed. Without an avatar or a published step the pace reads
-- as walking.
---@return string locomotion fact for the encounter attempt
function FieldRuntime:_stepLocomotion()
  if self:_isSurfing() then
    return "surf"
  end
  local avatar = self.playerAvatar
  if avatar ~= nil and type(avatar.status) == "function" then
    local status = avatar:status()
    if type(status) == "table" and status.durableState == "cycling" then
      return "cycle"
    end
  end
  local player = self.player
  if player ~= nil and type(player.movementTransaction) == "function" then
    local transaction = player:movementTransaction()
    if type(transaction) == "table" and transaction.speed == "run" then
      return "run"
    end
  end
  return "walk"
end

-- The native snow weather identity behind the ability rate stage: the
-- decomp checks WEATHER_SNOW exactly, so only snow names a weather
-- effect while every other arrival reads as none.
local SNOW_WEATHER_ID = 5
local FLASH_DARK_WEATHER_ID = 11
local FLASH_LIT_DARK_WEATHER_ID = 12

-- Decrements the live repel counter for one committed step and answers
-- the remaining steps plus whether this step spent the last one. Without
-- roamer state the counter reads spent and repel stays inactive instead
-- of faulting.
---@return integer remaining repel steps
---@return boolean true on the step that spends the last repel step
function FieldRuntime:_consumeRepelStep()
  local roamers = self.roamerState
  if type(roamers) ~= "table" then
    return 0, false
  end
  local woreOff = false
  if type(roamers.stepRepel) == "function" then
    woreOff = roamers:stepRepel()
  end
  if type(roamers.repelSteps) == "function" then
    local steps = roamers:repelSteps()
    if type(steps) == "number" and steps >= 0 then
      return math.floor(steps), woreOff
    end
  end
  return 0, woreOff
end

-- Claims the step that spends the last repel step: the standard wear-off
-- scene takes the field, and no later step effect -- the bike-shop call,
-- friendship, or a delayed encounter -- runs for this step. The standard
-- script identity is std_repel_wore_off 2022
-- (include/constants/std_script.h) as the compiled corpus names it,
-- started like the egg-hatch claim through the scene-script seam.
function FieldRuntime:_claimRepelWoreOff()
  local session = assert(self.session, "the wear-off claim requires the field session")
  local client = assert(self.scripts and self.scripts.client, "the wear-off claim requires the script client")
  local instanceId = client:startSceneScript("common.repel_wore_off", session.tick + 1)
  assert(instanceId ~= nil, "the wear-off claim starts the source repel scene")
end

-- Reads the played encounter flute for one committed step, matching the
-- native rate staging (field/encounter_check.c
-- ApplyFluteEffectToEncounterRate): black halves the table rate, white
-- boosts it by half, silence stages no flute. Without roamer state the
-- rate stages silence instead of faulting.
---@return string? "black", "white", or nil while silent
function FieldRuntime:_encounterFlute()
  local roamers = self.roamerState
  if type(roamers) ~= "table" or type(roamers.flute) ~= "function" then
    return nil
  end
  return roamers:flute()
end

-- The Bike Shop calls once the player has biked this many steps
-- (FieldSystem_UpdateBikeShop in src/field/field_control.c).
local BIKE_SHOP_CALL_STEPS = 1024
local BIKE_SHOP_TRIGGER = "gear.trigger.2"

-- Counts the steps the player started on the Bicycle this tick into the
-- steps-biked stat (PlayerAvatar_CountStep counts each as it begins).
function FieldRuntime:_countBikedSteps()
  local stats = assert(self.gameStats, "biked steps count on the live game stats")
  for _ = 1, self.player:takeBikedSteps() do
    stats:countBikedStep()
  end
end

-- FieldSystem_UpdateBikeShop: once the biked steps reach the threshold,
-- and until the shop has called, a processed step raises the shop's call
-- trigger and rings soon. The call script sets the got-call flag.
function FieldRuntime:_raiseBikeShopCall()
  local stats = assert(self.gameStats, "the Bike Shop call reads the live game stats")
  if stats:stepsBikedCount() < BIKE_SHOP_CALL_STEPS then
    return
  end
  if self.eventState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_SYS_GOT_BIKE_SHOP_CALL) then
    return
  end
  local gear = assert(self.pokegearState, "the Bike Shop call reads the live phone triggers")
  if gear:readPhone().triggers[BIKE_SHOP_TRIGGER] == true then
    return
  end
  assert(self.incomingCalls, "the Bike Shop call rings through the incoming calls"):setTrigger(BIKE_SHOP_TRIGGER, true)
end

-- FieldSystem_TryTriggerBillPCFullCall and
-- FieldSystem_TryTriggerOakDexProgressCall at the committed-battle
-- settlement: a PC with no empty box slot (Bill registered, his got-call
-- flag clear) raises his hurried slot-3 call, and every unacknowledged
-- fifty-owned national tier raises Oak's unhurried slot-4 call. The
-- caller gates the discarded-results catching tutorial.
function FieldRuntime:_raisePostBattlePhoneTriggers()
  local calls = self.incomingCalls
  if calls == nil then
    return
  end
  local gear = assert(self.pokegearState, "post-battle calls read the live phonebook")
  local contacts = gear:readPhone().contacts
  assert(type(contacts) == "table", "post-battle calls read the registered contacts")
  local mons = assert(self.monService, "Bill's call reads the live PC boxes")
  self:_raiseBillPcFullTrigger(calls, contacts, mons)
  if contacts[self:_pokegearTriggerContact(4)] ~= nil then
    local dex = assert(self.dexKnowledge, "Oak's call reads the live dex knowledge")
    local tier = math.floor(dex:countCaught("national") / 50)
    if tier > 0 then
      if tier > 9 then
        tier = 9
      end
      local ackFlag = FieldScriptSymbols.flagsByName.FLAG_SYS_OAK_ACKNOWLEDGED_NATIONAL_DEX_COMPLETION + tier
      if not self.eventState:isFlagSet(ackFlag) then
        calls:setTrigger(self:_pokegearTriggerKey(4), false)
      end
    end
  end
end

-- Derives the encounter lead facts from the live party: the slot-0 mon
-- behind ability, deterrence, held-item, gender, and nature effects, plus
-- the first alive mon behind repel and friendship. Egg slot-0 leads
-- arrive with no ability, matching the native state init; with no party
-- or no alive mon the facts stay absent and repel reads inactive rather
-- than faulting.
---@return { lead: table<string, unknown>?, leadAbility: string?, leadNature: integer?, leadGender: string?, firstAlive: table<string, unknown>? }
function FieldRuntime:_encounterLeadFacts()
  local facts = {}
  local service = self.monService
  if type(service) ~= "table" or type(service.partyCount) ~= "function" then
    return facts
  end
  if type(service.partyMon) ~= "function" then
    return facts
  end
  local count = service:partyCount()
  if type(count) ~= "number" or count < 1 then
    return facts
  end
  local lead = service:partyMon(0)
  if type(lead) ~= "table" then
    return facts
  end
  facts.lead = lead --[[@as table<string, unknown>]]
  if lead.isEgg ~= true then
    local ability = lead.ability
    if type(ability) == "string" then
      local EncounterService = require("libs.hgss.src.encounters.HgssEncounterService")
      local key = string.lower(ability)
      if EncounterService.LEAD_ABILITIES[key] == true then
        facts.leadAbility = key
      end
    end
    if type(lead.personality) == "number" then
      facts.leadNature = Personality.nature(lead.personality)
      local catalog = self.monCatalog
      if type(catalog) == "table" and type(catalog.species) == "function" then
        local species = catalog:species(lead.species)
        if type(species) == "table" and type(species.genderRatio) == "number" then
          local gender = Personality.gender(species.genderRatio, lead.personality)
          if gender == "male" or gender == "female" then
            facts.leadGender = gender
          end
        end
      end
    end
  end
  if type(service.leadAliveSlot) == "function" then
    local slot = service:leadAliveSlot()
    if type(slot) == "number" then
      local alive = service:partyMon(slot)
      if type(alive) == "table" then
        facts.firstAlive = alive --[[@as table<string, unknown>]]
      end
    end
  end
  return facts
end

-- Names the ability-stage weather for one arrival map: snow exactly,
-- silence everywhere else, matching the native weather check.
---@param map table<string, unknown>? arrival map under inspection
---@return string snow on snow weather, none otherwise
function FieldRuntime:_encounterWeather(map)
  if type(map) == "table" and map.effectiveWeatherId == SNOW_WEATHER_ID then
    return "snow"
  end
  return "none"
end

-- Whether a follower walks behind the player for the fishing bite bonus:
-- an active follower controller with an alive mon behind it, matching
-- the native follow check.
---@param hasAliveMon boolean the party holds an alive mon
---@return boolean
function FieldRuntime:_isFollowActive(hasAliveMon)
  if not hasAliveMon then
    return false
  end
  local following = self.followingMon
  if type(following) ~= "table" or type(following.isActive) ~= "function" then
    return false
  end
  return following:isActive() == true
end

-- The follower's zero-based party slot for battle launches, nil when no
-- follower walks behind the player. The slot matches the battle view's
-- party-slot mapping (BattleSystem_GetFollowMonSlot, 0xFF when absent).
---@return integer? follower party slot, nil without one out
function FieldRuntime:_launchFollowMonSlot()
  local service = self.monService
  if type(service) ~= "table" or type(service.leadAliveSlot) ~= "function" then
    return nil
  end
  local slot = service:leadAliveSlot()
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
    return nil
  end
  if not self:_isFollowActive(true) then
    return nil
  end
  return slot
end

-- Resets the step-driven encounter counters on map entry: the native field
-- system clears both counters whenever a warp completes. Fresh boot needs
-- no call; the composed service starts cleared.
function FieldRuntime:resetEncounterStepCounters()
  local service = self._encounters
  if service ~= nil then
    service:resetStepCounters()
  end
end

---@return boolean true while the avatar surfs
function FieldRuntime:_isSurfing()
  local avatar = self.playerAvatar
  if avatar == nil then
    return false
  end
  local status = avatar:status()
  return type(status) == "table" and status.durableState == "surfing"
end

function FieldRuntime:_saveCheckpoint()
  return assert(self.saveCoordinator, "field runtime has no save coordinator"):save()
end

-- Manual-save feedback stepper (one fixed tick): plays SEQ_SE_DP_SAVE once
-- the saved-message printer reaches its close wait, holds the message for
-- SAVE_HOLD_FRAMES, then auto-closes like touch_save_app.c CloseApp. The
-- hold covers the whole audible jingle (SEQ_SE_DP_SAVE runs about 1.23s,
-- roughly 37 field ticks through its release tail), so the saving pose
-- stays held until the jingle ends instead of restoring mid-play. The
-- open-time callbacks own pose restoration; this stepper only times the
-- jingle and the hold. A box closed externally before the print simply
-- never plays the jingle; its cancel/error callback already restored.
function FieldRuntime:_stepSaveFeedback()
  local feedback = self.saveFeedback
  if feedback == nil then
    return
  end
  local session = self.session
  local dialogue = session ~= nil and session.dialogue or nil
  if dialogue == nil or not dialogue:isModal() then
    return
  end
  local status = dialogue:status()
  if feedback.sePlayed ~= true then
    if status.state ~= "WAITING_CLOSE" and status.state ~= "CLOSING" and status.state ~= "CLOSED" then
      return
    end
    local audio = self.audio or (self.scriptHosts ~= nil and self.scriptHosts.audio or nil)
    assert(audio ~= nil and type(audio.play) == "function", "manual Save requires an audio host for the jingle")
    audio:play("SEQ_SE_DP_SAVE")
    feedback.sePlayed = true
    feedback.hold = 0
    return
  end
  feedback.hold = (feedback.hold or 0) + 1
  if feedback.hold >= 37 then
    dialogue:close()
  end
end

-- The fishing rods' runtime scripts by item; the Bicycle has its own.
local ROD_BY_ITEM = { OLD_ROD = "old_rod", GOOD_ROD = "good_rod", SUPER_ROD = "super_rod" }

-- Uses a field-use key item (ItemCheckUseFunc_Bicycle/_FishingRod) from
-- the Bag or its registered slot, checked over fresh world facts: an
-- allowed use starts the item's script; a refused registered use prints
-- the item check's refusal in the field (RegisteredItem_GoToPrintErrorTask),
-- while the Bag answers its own refusals before leaving and a refusal here
-- is an admission fault. Answers false for items without a field use.
---@param itemKey string
---@param registered boolean whether the use came from a registered slot
---@return boolean true when the use claimed the field
function FieldRuntime:useKeyItem(itemKey, registered)
  -- The Berry Pots key item is a direct registered-slot application
  -- behind the same safe arbitration as every registered edge: an
  -- owned registration asks the application host for the direct
  -- launch (no retained Start Menu, no script lane), and the item
  -- is never consumed. The Bag route never reaches here; it nests
  -- the same planter inside PartyMenuFlow.
  if itemKey == "BERRY_POTS" then
    local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
    local bag = assert(self.bagService, "planter use requires the bag service")
    if bag:quantity(itemKey) <= 0 then
      return false
    end
    local session = assert(self.session, "planter use requires the field session")
    local host = assert(self.applicationHost, "planter use requires the application host")
    return host:requestLaunch(session.tick + 1, FieldApplicationIds.BERRY_POTS)
  end
  -- The Unown Report is a direct registered-slot application with
  -- no source item check, target, consumption, or map restriction:
  -- an owned registration claims the private report builtin, and a
  -- slot the scheduler cannot claim admits nothing. The Bag route
  -- never reaches here; it nests the same book inside PartyMenuFlow.
  if itemKey == "UNOWN_REPORT" then
    local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
    local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
    local bag = assert(self.bagService, "report use requires the bag service")
    if bag:quantity(itemKey) <= 0 then
      return false
    end
    local session = assert(self.session, "report use requires the field session")
    local client = assert(self.scripts and self.scripts.client, "report use requires the script client")
    local started = client:startApplicationScript(BuiltinScripts.UNOWN_REPORT_SCRIPT, session.tick + 1)
    if started == nil or started == ScriptInteractionClient.RESULTS.blocked then
      return false
    end
    return true
  end
  -- The registered quick-use button refuses outright inside a live
  -- contest hunt, exactly like the native registered-use entry.
  if registered == true and self:_contestHuntContext() then
    return false
  end
  local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")
  if not FieldMovePolicy.hasKeyItemCheck(itemKey) then
    return false
  end
  local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
  local FieldMoveContext = require("game.hgss.src.field.FieldMoveContext")
  local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
  local decision = FieldMovePolicy.checkKeyItem(itemKey, FieldMoveContext.capture(self:_menuFieldSources()()))
  local rod = ROD_BY_ITEM[itemKey]
  local scriptId = rod ~= nil and BuiltinScripts.FISHING_SCRIPTS[rod] or BuiltinScripts.BICYCLE_SCRIPT
  if decision.kind ~= "ok" then
    if not registered then
      error("pokemon.key_item admission refused: " .. tostring(decision.kind), 0)
    end
    scriptId = assert(
      BuiltinScripts.ITEM_USE_REFUSAL_SCRIPTS[decision.kind],
      "key item refusal has no message: " .. tostring(decision.kind)
    )
  end
  local session = assert(self.session, "key item use requires the field session")
  local client = assert(self.scripts and self.scripts.client, "key item use requires the script client")
  local started = client:startApplicationScript(scriptId, session.tick + 1)
  if started == nil or started == ScriptInteractionClient.RESULTS.blocked then
    error("key item use scheduling failed without a foreground claim", 0)
  end
  return true
end

-- Uses a direct in-place bag item (bag_app.c BagApp_TryUseItemInPlace and
-- the Honey menu use): repels arm the roamer counter from their cataloged
-- step count, flutes set the encounter flute without being consumed, and
-- honey spends one item into the Sweet Scent encounter script. An
-- already-active repel keeps every item and reports that the effect
-- lingers. Items without a cataloged direct use are an admission fault.
-- Like the Escape Rope, the bag closes on use instead of staying open on
-- the dialog the way retail does: the menu flow has no channel to publish
-- a bag message, so the field prints the Bag-bank dialog.
---@param itemKey string
---@return unknown the scheduler claim on success
function FieldRuntime:useFieldItem(itemKey)
  local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
  local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
  local bag = assert(self.bagService, "direct item use requires the bag service")
  local definition = bag:catalog():item(itemKey)
  local directUse = definition.directUse
  if type(directUse) ~= "table" then
    error("pokemon.field_item admission without a direct in-place use: " .. tostring(itemKey), 0)
  end
  local kind = directUse.kind
  local scriptId
  if kind == "repel" then
    local roamers = assert(self.roamerState, "repel use requires the field roamer owner")
    if roamers:repelSteps() > 0 then
      scriptId = BuiltinScripts.REPEL_ACTIVE_SCRIPT
    else
      roamers:setRepelSteps(assert(directUse.steps, "repel use carries its step count"))
      assert(bag:take(itemKey, 1), "repel use requires the item in the bag")
      scriptId = BuiltinScripts.REPEL_USE_SCRIPT
    end
  elseif kind == "flute" then
    local roamers = assert(self.roamerState, "flute use requires the field roamer owner")
    local flute = assert(directUse.flute, "flute use carries its flute")
    roamers:setFlute(flute)
    scriptId = assert(BuiltinScripts.FLUTE_SCRIPTS[flute], "flute use names its dialog")
  elseif kind == "honey" then
    assert(bag:take(itemKey, 1), "honey use requires the item in the bag")
    scriptId = BuiltinScripts.HONEY_SWEET_SCENT_SCRIPT
  else
    error("pokemon.field_item admission names an unknown direct use: " .. tostring(kind), 0)
  end
  local session = assert(self.session, "direct item use requires the field session")
  local client = assert(self.scripts and self.scripts.client, "direct item use requires the script client")
  local worldState = assert(self.scripts.worldState, "direct item use writes its script arguments")
  if kind == "honey" then
    -- Honey performs the lead's Sweet Scent: the scent task reads its
    -- performer from the first special variable like the move path.
    worldState:setVar(0x8000, 0)
  else
    -- The dialog names the used item: its native identity rides the
    -- first special variable for the item-name text value.
    worldState:setVar(0x8000, assert(definition.nativeId, "direct item use names its native identity"))
  end
  for id = 0x8001, 0x8003 do
    worldState:setVar(id, 0)
  end
  local started = client:startApplicationScript(scriptId, session.tick + 1)
  if started == nil or started == ScriptInteractionClient.RESULTS.blocked then
    error("direct item use scheduling failed without a foreground claim", 0)
  end
  return started
end

-- The synchronous child-to-field admission command behind the host's
-- field_action results. Queues the converged request, then claims the
-- scheduler foreground synchronously: a normal return guarantees the
-- claim already exists. A refused queue or failed schedule discards
-- only the still-unclaimed pending request and raises an attributed
-- admission error into the host failure path; it never returns false
-- or nil, which the host would mistake for a scheduled action. The
-- launching UI batch stays with the disposed child and never reaches
-- the task, which first polls on a later scheduler tick.
---@param actionId string
---@param request table<string, unknown>?
---@return unknown the scheduler claim on success
function FieldRuntime:_admitFieldAction(actionId, request)
  if actionId == "vanilla.save" then
    return self:_saveCheckpoint()
  end
  if actionId == "vanilla.retire" then
    -- Retire is the native exit standard script through the ordinary
    -- menu dispatch: the script owns the prompt, the Yes/No return to
    -- the live visit or hunt, and the warp home or to judging.
    local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
    local session = assert(self.session, "field admission requires the field session")
    local client = assert(self.scripts and self.scripts.client, "field admission requires the script client")
    local scriptId = "common.safari_exit"
    local retireLabel = "safari retire"
    if self:_contestHuntContext() then
      scriptId = "common.bug_contest_retire"
      retireLabel = "contest retire"
    end
    local started = client:startApplicationScript(scriptId, session.tick + 1)
    if started == nil or started == ScriptInteractionClient.RESULTS.blocked then
      error(retireLabel .. " admission scheduling failed without a foreground claim", 0)
    end
    return started
  end
  if actionId == "pokemon.key_item" then
    local itemKey = assert(request and request.item, "key item admission names its item")
    -- The Bag checked the use on selection; a world that changed since
    -- refuses here instead of scheduling.
    local started = self:useKeyItem(itemKey, false)
    assert(started, "key item admission requires a field-use key item")
    return started
  end
  if actionId == "pokemon.field_item" then
    local itemKey = assert(request and request.item, "direct item admission names its item")
    return self:useFieldItem(itemKey)
  end
  if actionId == "pokemon.field_move" and type(request) == "table" and request.move == "water_stone" then
    -- The Water Stone chamber use never reaches the field-move queue: the
    -- source checks the spot before any party picker opens, spends no
    -- stone, and jumps straight to the chamber reaction script with the
    -- item identity in the first special variable.
    local FieldMoveContext = require("game.hgss.src.field.FieldMoveContext")
    local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
    local context = FieldMoveContext.capture(self:_menuFieldSources()())
    local reaction = AlphRules.hiddenReaction(
      context.mapSymbol --[[@as string]],
      context.localX --[[@as integer]],
      context.localZ --[[@as integer]],
      context.facing --[[@as string]],
      "water_stone"
    )
    if reaction == nil then
      error("pokemon.field_move admission refused: water_stone chamber", 0)
    end
    local session = assert(self.session, "field admission requires the field session")
    local client = assert(self.scripts and self.scripts.client, "field admission requires the script client")
    local worldState = assert(self.scripts.worldState, "direct item use writes its script arguments")
    local bag = assert(self.bagService, "chamber item use requires the bag service")
    worldState:setVar(
      0x8000,
      assert(bag:catalog():item("WATER_STONE").nativeId, "the Water Stone names its native identity")
    )
    for id = 0x8001, 0x8003 do
      worldState:setVar(id, 0)
    end
    local started = client:startApplicationScript(reaction.scriptId, session.tick + 1)
    if started == nil or started == ScriptInteractionClient.RESULTS.blocked then
      error("pokemon.field_move admission scheduling failed without a foreground claim", 0)
    end
    return started
  end
  assert(actionId == "pokemon.field_move", "unknown field action " .. tostring(actionId))
  local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
  local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
  local composition = assert(self.partyMenu, "field admission requires the menu composition")
  local fieldMoves = assert(composition.fieldMoves, "field admission requires the field runtime")
  local flowRequest = assert(request, "field admission requires its request")
  assert(type(flowRequest.move) == "string", "field admission requires its move key")
  -- Fresh world facts for the admission recheck: the flow checked
  -- moments ago, but badges, maps, and facing may have changed since
  -- boot ambient was captured, so rechecks run on current facts.
  -- Travel rides along for return planning; other moves ignore it.
  -- A refused recheck raises below instead of scheduling.
  local FieldMoveContext = require("game.hgss.src.field.FieldMoveContext")
  local sources = self:_menuFieldSources()()
  local context = FieldMoveContext.capture(sources)
  local travel = nil
  if composition.fieldTravel ~= nil then
    travel = composition.fieldTravel:capture()
  end
  -- Fly is the one field move that needs the region-map facts: the source
  -- selector needs the live map context and the player's confirmed flypoint
  -- set, both read from the composed companion feature. Other moves ignore
  -- them.
  local mapContext, destinations = nil, nil
  if flowRequest.move == "fly" then
    local gear = assert(self.pokegear, "fly admission requires the composed companion feature")
    mapContext = gear.mapContext()
    destinations = gear.flyDestinations()
  end
  local queued = fieldMoves:queue({
    move = flowRequest.move,
    slot = flowRequest.slot,
    moveSlot = flowRequest.moveSlot,
    partyRevision = flowRequest.partyRevision,
    context = context,
    travel = travel,
    mapContext = mapContext,
    destinations = destinations,
  })
  local session = assert(self.session, "field admission requires the field session")
  local client = assert(self.scripts and self.scripts.client, "field admission requires the script client")
  if type(queued) == "table" and queued.kind == "already_active" then
    -- Retail menu Strength with the permission already set runs the menu
    -- script, which reads FLAG_STRENGTH_ACTIVE and says Strength is in use.
    -- FieldMove_SetArgs writes special variables 8000 through 8003, even
    -- though the menu script currently consumes only the selected slot.
    for id = 0x8000, 0x8003 do
      self.scripts.worldState:setVar(id, id == 0x8000 and flowRequest.slot or 0)
    end
    local facingActor = context.facingActor
    local reply = client:startApplicationScript(
      "common.menu_strength",
      session.tick + 1,
      facingActor and { selfActor = facingActor.identity } or nil
    )
    if reply == ScriptInteractionClient.RESULTS.blocked then
      error("pokemon.field_move admission scheduling failed without a foreground claim", 0)
    end
    return reply
  end
  if type(queued) ~= "table" or queued.kind ~= "accepted" then
    error("pokemon.field_move admission refused: " .. tostring(queued and queued.kind), 0)
  end
  -- Moves whose party-menu use runs a script that owns the whole move: the
  -- retail menu scripts (cues, effect, aftermath) and the runtime Sweet
  -- Scent script.
  local menuScript = ({
    cut = "common.menu_cut",
    strength = "common.menu_strength",
    surf = "common.menu_surf",
    waterfall = "common.menu_waterfall",
    rock_climb = "common.menu_rock_climb",
    whirlpool = "common.menu_whirlpool",
    rock_smash = "common.menu_rock_smash",
    headbutt = "common.menu_headbutt",
    sweet_scent = BuiltinScripts.SWEET_SCENT_SCRIPT,
  })[flowRequest.move]
  if flowRequest.move == "flash" then
    if context.alphFlashSpot then
      -- The chamber spot runs its exact reaction script (the shake that
      -- opens the secret room), never the ordinary cave illumination.
      local reaction = AlphRules.hiddenReaction(
        context.mapSymbol --[[@as string]],
        context.localX --[[@as integer]],
        context.localZ --[[@as integer]],
        context.facing --[[@as string]],
        "flash"
      )
      menuScript = assert(reaction, "the Alph Flash spot names its chamber reaction").scriptId
    else
      menuScript = "common.menu_flash"
    end
  end
  if menuScript ~= nil then
    -- Menu scripts read the party slot from the first special variable and
    -- the struck object as their last-talked actor. The admission queue only
    -- vetted eligibility.
    fieldMoves:discardPending()
    -- Mirror FieldMove_SetArgs(fieldSystem, partySlot, 0, 0, 0) so a
    -- preceding script cannot leave stale move arguments behind.
    for id = 0x8000, 0x8003 do
      self.scripts.worldState:setVar(id, id == 0x8000 and flowRequest.slot or 0)
    end
    local target = (
      flowRequest.move == "cut"
      or flowRequest.move == "strength"
      or flowRequest.move == "rock_smash"
      or flowRequest.move == "headbutt"
    )
        and context.facingActor
      or nil
    local reply = client:startApplicationScript(
      menuScript,
      session.tick + 1,
      target ~= nil and { selfActor = target.identity } or nil
    )
    if reply == ScriptInteractionClient.RESULTS.blocked then
      error("pokemon.field_move admission scheduling failed without a foreground claim", 0)
    end
    return reply
  end
  if flowRequest.move == "escape_rope" then
    -- At the northeast chamber spot the Rope opens the secret room instead
    -- of escaping, and the source spends no rope on that branch.
    local reaction = AlphRules.hiddenReaction(
      context.mapSymbol --[[@as string]],
      context.localX --[[@as integer]],
      context.localZ --[[@as integer]],
      context.facing --[[@as string]],
      "escape_rope"
    )
    if reaction ~= nil then
      fieldMoves:discardPending()
      local worldState = assert(self.scripts.worldState, "chamber item use writes its script arguments")
      local bag = assert(self.bagService, "chamber item use requires the bag service")
      worldState:setVar(
        0x8000,
        assert(bag:catalog():item("ESCAPE_ROPE").nativeId, "the Escape Rope names its native identity")
      )
      for id = 0x8001, 0x8003 do
        worldState:setVar(id, 0)
      end
      local started = client:startApplicationScript(reaction.scriptId, session.tick + 1)
      if started == nil or started == ScriptInteractionClient.RESULTS.blocked then
        error("pokemon.field_move admission scheduling failed without a foreground claim", 0)
      end
      return started
    end
    -- The Rope is spent as the bag closes, before the return animation.
    assert(self.bagService:take("ESCAPE_ROPE", 1), "the Escape Rope use requires the item in the bag")
  end
  local started = client:startApplicationScript(BuiltinScripts.FIELD_MOVE_ENTRY_SCRIPT, session.tick + 1)
  if started == nil or started == ScriptInteractionClient.RESULTS.blocked then
    fieldMoves:discardPending()
    error("pokemon.field_move admission scheduling failed without a foreground claim", 0)
  end
  return started
end

-- Apply effective weather to a runtime map: resolve the catalog rules
-- against the injected date/penalty and event state, store
-- effectiveWeatherId for headless inspection, and select the fog preset
-- (the generated base fog when unchanged, catalog preset otherwise).
function FieldRuntime:_applyEffectiveWeather(runtimeMap)
  self:_retireFlashDarkness(runtimeMap)
  runtimeMap.effectiveWeatherId = nil
  local base = runtimeMap.renderEnvironment.baseWeatherId
  local date = self.weatherClock:today()
  local hasPenalty = self.weatherClock:hasPenalty()
  local effective = FieldWeatherResolver.resolve(self.weatherCatalog, {
    mapId = runtimeMap.mapId,
    baseWeatherId = base,
    eventState = self.eventState,
    date = date,
    hasPenalty = hasPenalty,
  })
  self:_setLiveWeather(runtimeMap, effective)
end

function FieldRuntime:_setLiveWeather(runtimeMap, weatherId, captureFlashCameraOffset)
  assert(type(runtimeMap) == "table", "live weather requires a runtime map")
  assert(type(weatherId) == "number" and weatherId % 1 == 0, "live weather id must be an integer")
  local environment = assert(runtimeMap.renderEnvironment, "live weather requires the runtime render environment")
  local catalogPreset = assert(self.weatherCatalog.presets[weatherId], "live weather id has no catalog preset")
  local preset = weatherId == environment.baseWeatherId and environment.baseFog or catalogPreset
  local previousWeatherId = runtimeMap.effectiveWeatherId
  if previousWeatherId == weatherId then
    -- Reapplying a resolved weather must not restart its source effect.
    if weatherId == FLASH_DARK_WEATHER_ID then
      assert(runtimeMap.flashDarknessScale == 1, "active dark weather retains its closed aperture")
    elseif weatherId == FLASH_LIT_DARK_WEATHER_ID then
      assert(runtimeMap.flashDarknessScale ~= nil, "active lit darkness retains its aperture")
      if runtimeMap.flashDarknessPhase == nil then
        assert(runtimeMap.flashDarknessScale == 4, "settled lit darkness retains its open aperture")
      end
    end
  elseif weatherId == FLASH_DARK_WEATHER_ID then
    if previousWeatherId == FLASH_LIT_DARK_WEATHER_ID then
      self:_retireFlashDarkness(runtimeMap)
    end
    runtimeMap.flashDarknessScale = 1
    runtimeMap.flashDarknessTicks = nil
    runtimeMap.flashDarknessPhase = nil
  elseif weatherId == FLASH_LIT_DARK_WEATHER_ID then
    if previousWeatherId == FLASH_DARK_WEATHER_ID then
      local lease = runtimeMap.flashDarknessFadeLease
      if lease ~= nil then
        self.screenFade:clearIfCurrent(lease)
      end
      runtimeMap.flashDarknessPhase = "fade_out"
      runtimeMap.flashDarknessFadeLease = self.screenFade:startFade({
        direction = "out",
        color = "white",
        duration = 6,
        speed = 1,
        screenScope = "main",
      })
      runtimeMap.flashDarknessScale = 1
      runtimeMap.flashDarknessTicks = nil
    else
      runtimeMap.flashDarknessScale = 4
      runtimeMap.flashDarknessTicks = nil
      runtimeMap.flashDarknessPhase = nil
    end
  elseif previousWeatherId == FLASH_DARK_WEATHER_ID or previousWeatherId == FLASH_LIT_DARK_WEATHER_ID then
    self:_retireFlashDarkness(runtimeMap)
  end
  runtimeMap.effectiveWeatherId = weatherId
  self.lastEffectiveWeatherId = weatherId
  environment.fog = preset
  if self.gymMechanism ~= nil then
    self.gymMechanism:applyEnvironment(runtimeMap)
  end
  -- Dark-cave weather uses a max-density black fog preset that would bake
  -- every fog-gated billboard to pitch black. The retail Flash aperture
  -- (flash_darkness) provides the cave darkness instead, so actors stay
  -- exempt exactly like the Ecruteak gym's fog exemption.
  if runtimeMap.flashDarknessScale ~= nil then
    environment.actorFogEnabled = false
  end
  if captureFlashCameraOffset and self.player ~= nil and self.camera ~= nil then
    self:_captureFlashDarknessCameraOffset(runtimeMap, self.player, self.camera)
  end
end

function FieldRuntime:_captureFlashDarknessCameraOffset(runtimeMap, player, camera)
  if runtimeMap.flashDarknessScale == nil or runtimeMap.flashDarknessCameraOffset ~= nil then
    return
  end
  local playerPosition = player:renderPositionInto({}, 1)
  local eye = assert(camera.eye, "Flash camera anchor requires a camera eye")
  runtimeMap.flashDarknessCameraOffset = {
    x = (eye.x - playerPosition.x) / 3,
    y = (eye.y - playerPosition.y) / 3,
    z = (eye.z - playerPosition.z) / 3,
  }
end

-- Advances the Flash effect on the field's source tick. The white fades use
-- the existing script fade owner so their MAIN-only cover shares its normal
-- publication and cleanup rules.
function FieldRuntime:_advanceFlashDarkness(runtimeMap)
  if runtimeMap == nil then
    return
  end
  local phase = runtimeMap.flashDarknessPhase
  if phase == "fade_out" and self.screenFade:fadeDone() then
    local lease = assert(runtimeMap.flashDarknessFadeLease, "Flash fade phase owns its fade lease")
    if not self.screenFade:clearIfCurrent(lease) then
      self:_settleFlashDarkness(runtimeMap)
      return
    end
    runtimeMap.flashDarknessFadeLease = self.screenFade:startFade({
      direction = "in",
      color = "white",
      duration = 6,
      speed = 1,
      screenScope = "main",
    })
    runtimeMap.flashDarknessPhase = "fade_in"
  elseif phase == "fade_in" and self.screenFade:fadeDone() then
    local lease = assert(runtimeMap.flashDarknessFadeLease, "Flash fade phase owns its fade lease")
    if not self.screenFade:clearIfCurrent(lease) then
      self:_settleFlashDarkness(runtimeMap)
      return
    end
    runtimeMap.flashDarknessFadeLease = nil
    runtimeMap.flashDarknessPhase = "grow"
    runtimeMap.flashDarknessTicks = 0
  elseif phase == "grow" then
    local ticks = math.min(24, assert(runtimeMap.flashDarknessTicks) + 1)
    runtimeMap.flashDarknessTicks = ticks
    runtimeMap.flashDarknessScale = 1 + 3 * ticks / 24
    if ticks == 24 then
      runtimeMap.flashDarknessTicks = nil
      runtimeMap.flashDarknessPhase = nil
    end
  end
end

function FieldRuntime:_settleFlashDarkness(runtimeMap)
  local weatherId = runtimeMap.effectiveWeatherId
  if weatherId ~= FLASH_DARK_WEATHER_ID and weatherId ~= FLASH_LIT_DARK_WEATHER_ID then
    self:_retireFlashDarkness(runtimeMap)
    return
  end
  runtimeMap.flashDarknessFadeLease = nil
  runtimeMap.flashDarknessPhase = nil
  runtimeMap.flashDarknessTicks = nil
  runtimeMap.flashDarknessScale = weatherId == FLASH_LIT_DARK_WEATHER_ID and 4 or 1
end

function FieldRuntime:_retireFlashDarkness(runtimeMap)
  local lease = runtimeMap.flashDarknessFadeLease
  if lease ~= nil then
    self.screenFade:clearIfCurrent(lease)
  end
  runtimeMap.flashDarknessFadeLease = nil
  runtimeMap.flashDarknessPhase = nil
  runtimeMap.flashDarknessTicks = nil
  runtimeMap.flashDarknessScale = nil
  runtimeMap.flashDarknessCameraOffset = nil
  local environment = runtimeMap.renderEnvironment
  if type(environment) == "table" then
    environment.actorFogEnabled = nil
  end
end

-- Advance the active map's field lighting from the injected local clock,
-- every runtime update (unlike weather, which only samples its clock on map
-- activation). A render environment without a `fieldTimeSeconds` field
-- carries no live time-of-day state to advance. The banded animated-prop
-- clip swap is a separate, presentation-only concern that lives on the
-- scene runtime rather than the render environment.
function FieldRuntime:_refreshFieldTimeOfDay()
  local runtimeMap = self.runtimeMap
  local environment = runtimeMap and runtimeMap.renderEnvironment
  if environment == nil or environment.fieldTimeSeconds == nil then
    return
  end
  local now = self._timeOfDaySample or {}
  self._timeOfDaySample = now
  self.localClock:nowLocalInto(now)
  local seconds = now.hour * 3600 + now.minute * 60 + now.second
  environment.fieldTimeSeconds = seconds
  local sceneRuntime = runtimeMap.sceneRuntime
  if sceneRuntime and sceneRuntime.setTimeBand then
    sceneRuntime:setTimeBand(TimeOfDayProps.bandForSeconds(seconds))
  end
end

-- Take the staged destination for this resolution once it is finished. A
-- completed window is transferred to the swap owner when this returns; until
-- then the transition still owns it, so a failure here leaves a releasable
-- stage behind instead of an orphaned cell task.
---@param matrixMemberId integer
---@param anchorX integer
---@param anchorZ integer
---@return FieldRuntimePhysicalSwap?
function FieldRuntime:_takeDestinationStage(matrixMemberId, anchorX, anchorZ)
  local transition = self.transition
  if transition == nil then
    return nil
  end
  local stage = transition:destinationStageFor(matrixMemberId, anchorX, anchorZ)
  if stage == nil then
    return nil
  end
  local swap = stage:finish()
  transition:takeDestinationStage()
  return swap
end

-- Select the physical owner for a discontinuous outdoor destination. A
-- matching matrix is reusable only when its resident window is centered on
-- the destination cell; otherwise the new owner remains transition-owned
-- until the prepared swap commits.
---@param logicalMap RuntimeFieldMap
---@param position { fieldX: integer, fieldZ: integer }
---@param matrixMemberId integer
---@return FieldRuntimePhysicalSwap
function FieldRuntime:_stagePhysicalCoverage(logicalMap, position, matrixMemberId)
  local coordinator = assert(self.worldSwapCoordinator, "field runtime has no world-swap coordinator")
  -- A covered transition may already have staged this exact destination while the
  -- cover was up; the resolution then adopts that finished window instead of
  -- rebuilding it on the frame that finishes loading.
  local staged =
    self:_takeDestinationStage(matrixMemberId, math.floor(position.fieldX / 32), math.floor(position.fieldZ / 32))
  if staged ~= nil then
    return staged
  end
  return coordinator:stagePhysicalCoverage(logicalMap, position, matrixMemberId)
end

-- Begin staging the destination under the held cover, before it is resolved.
-- Destination planning is a scene-free coordinate decision over generated field
-- data: arrival coordinates and outdoor membership come from the map record and
-- catalog, so the plan is the one authoritative arrival decision for every kind
-- of destination. What the stage then stages is the destination runtime load
-- itself, for every destination, plus a new physical window only where the
-- live one cannot serve the arrival. The resolution reads the published runtime
-- instead of loading it again, so no destination pays its whole map load in the
-- frame that finishes loading.
---@param sourceMap table<string, unknown>
---@param warp table<string, unknown>
---@param dynamicWarp table<string, unknown>?
---@return { advance: fun(units: integer): integer, isReady: fun(): boolean, release: fun(), plan: WarpSystem.DestinationPlan }
function FieldRuntime:beginDestinationStage(sourceMap, warp, dynamicWarp)
  local coordinator = assert(self.worldSwapCoordinator, "field runtime has no world-swap coordinator")
  local runtimeSelf = self
  local loader = self.mapLoader
  local function loadMetadata(_, idOrSymbol)
    return loader:loadLogical(idOrSymbol)
  end
  local plan = WarpSystem.destinationPlan({ load = loadMetadata }, sourceMap, warp, dynamicWarp)
  -- The plan located its map through scene-free metadata; the runtime
  -- resolution still reads the loaded map, under this one plan's arrivals and
  -- through the identity the record named.
  plan.metadataOnly = true
  local position = { fieldX = plan.coordinates.fieldX, fieldZ = plan.coordinates.fieldZ }
  -- The compiled scene record is the area-type authority, but it is read once
  -- by the staged runtime load. Window membership is decided from that
  -- validated runtime when preparation completes, not by a separate parse.
  local matrixMemberId, anchorX, anchorZ = nil, nil, nil
  local stageIndex = nil
  local needsWindow = false
  ---@type FieldMapLoader.StagedTask?
  local loadTask = loader:beginLoad(plan.selector)
  ---@type FieldRuntimePhysicalSwap?
  local swap = nil
  local stage = { plan = plan }
  function stage:advance(units)
    assert(type(units) == "number" and units >= 0 and units % 1 == 0, "destination staging consumes integral work")
    local consumed = 0
    if loadTask ~= nil then
      consumed = consumed + loadTask:advance(units)
      if not loadTask:isReady() then
        return consumed
      end
      -- The destination runtime publishes through the loader's own entry cache
      -- exactly once; its validated scene then decides whether this arrival
      -- needs a new physical window.
      local loadedMap = loadTask:takeResult()
      loadTask = nil
      if loadedMap.scene.type == "outdoor" then
        matrixMemberId = mapMatrixMemberId(runtimeSelf, loadedMap)
        anchorX = math.floor(position.fieldX / FieldGrid.CELL_TILES)
        anchorZ = math.floor(position.fieldZ / FieldGrid.CELL_TILES)
        local current = runtimeSelf.physicalCoverage
        -- Same-anchor reuse also requires the same selected index:
        -- a coverage staged under another layout generation (the
        -- safari visit layout binds at admission) never survives
        -- into a destination planned under the current one.
        needsWindow = not (
          current ~= nil
          and current.matrixMemberId == matrixMemberId
          and current.anchorX == anchorX
          and current.anchorZ == anchorZ
          and current.index == loader:selectedFieldCellIndex()
        )
        if needsWindow then
          stageIndex = loader:selectedFieldCellIndex()
          swap = coordinator:beginPhysicalCoverage(loadedMap, position, assert(matrixMemberId))
        end
      end
    end
    if not needsWindow then
      return consumed
    end
    local window = assert(swap, "a finished destination load owns its physical window")
    return consumed + assert(window.task, "a staging window owns its task"):advance(units - consumed)
  end
  function stage:isReady()
    if loadTask ~= nil then
      return false
    end
    if not needsWindow then
      return true
    end
    return swap ~= nil and swap.task ~= nil and swap.task:isReady()
  end
  -- Whether this finished stage describes the physical window a resolution is
  -- about to need.
  function stage:matches(candidateMatrixMemberId, candidateAnchorX, candidateAnchorZ)
    if not needsWindow then
      return false
    end
    return matrixMemberId == candidateMatrixMemberId
      and anchorX == candidateAnchorX
      and anchorZ == candidateAnchorZ
      and stageIndex == loader:selectedFieldCellIndex()
  end
  -- Transfer the finished window into the swap record exactly once.
  function stage:finish()
    assert(swap ~= nil, "destination stage has no finished window")
    return coordinator:finishPhysicalCoverage(swap)
  end
  function stage:release()
    if loadTask ~= nil then
      loadTask:release()
      loadTask = nil
    end
    if swap ~= nil and swap.task ~= nil then
      coordinator:releasePhysicalCoverage(swap)
    end
  end
  return stage
end

-- Fallible warp preparation, run by FieldTransition while the source map is
-- still authoritative: construct the destination player, camera, and player
-- visual, then stage logical residency as the final ownership-bearing step.
-- The coordinator keeps the source logical world live until the hidden commit.
---@param resolution table<string, unknown>
---@param facing FieldDirection
---@return table<string, unknown> prepared destination player, camera, and player visual
function FieldRuntime:_prepareSwap(resolution, facing)
  return assert(self.worldSwapCoordinator, "field runtime has no world-swap coordinator"):prepare(resolution, facing)
end

-- Dispose only transition-owned physical state. A reused coverage remains
-- owned by the runtime, while a staged replacement is released once on abort.
---@param resolution table<string, unknown>?
---@param prepared table<string, unknown>?
---@return nil
function FieldRuntime:_disposePreparedSwap(resolution, prepared)
  return assert(self.worldSwapCoordinator, "field runtime has no world-swap coordinator"):abort(resolution, prepared)
end

-- The irreversible current-map ownership transfer, run by FieldTransition
-- only after every fallible preparation step succeeded. Logical residency is
-- published first; runtime/session pointers and physical ownership follow.
---@param resolution table<string, unknown>
---@param prepared table<string, unknown>
---@return nil
function FieldRuntime:_commitSwap(resolution, _, prepared)
  return assert(self.worldSwapCoordinator, "field runtime has no world-swap coordinator"):commit(
    resolution,
    _,
    prepared
  )
end

function FieldRuntime:destinationWorldPresentable()
  return self.session:destinationWorldPresentable()
end

function FieldRuntime:acknowledgeDestinationPresentation()
  self.session:acknowledgeDestinationPresentation()
end

-- The presentation cap for the live camera: the largest magnification that
-- still fits the complete live canonical frustum inside the central 4:3
-- reference, derived from the actual rendered rectangle (never a rounded
-- allocation proxy) and the live canonical aspect.
---@param referenceFrame LayoutGeometry.Rect central 4:3 frame in host units
---@param worldViewport LayoutGeometry.Rect actual rendered rectangle in host units
---@return number presentation magnification cap relative to the canonical view
local function canonicalPresentationCap(referenceFrame, worldViewport)
  local aspect = worldViewport.width / worldViewport.height
  return math.min(
    referenceFrame.height / worldViewport.height,
    (referenceFrame.width / worldViewport.width) * (aspect / (4 / 3))
  )
end

---@param camera FieldCamera
function FieldRuntime:configureCameraProjection(camera)
  local world = assert(self.viewport.worldViewport, "field projection requires the actual world rectangle")
  local ref = assert(self.viewport.referenceFrame, "field projection requires the central reference frame")
  local measurement = self.presentationDisplay
  local ratio = 1
  if measurement ~= nil then
    ratio = assert(measurement.pixelRatio, "field presentation needs its measured pixel ratio")
  end
  local physical = assert(self.fieldPixelScale, "field projection requires its pixel scale"):resolvedScale()
  local aspect = world.width / world.height
  local capZoom = canonicalPresentationCap(ref, world)
  local desiredZoom = 192 * physical / (world.height * ratio)
  camera:setProjectionAspect(aspect)
  camera:setZoom(math.min(desiredZoom, capZoom))
end

function FieldRuntime:_updateCameraProjection()
  local ref = self.viewport.referenceFrame
  local measurement = self.presentationDisplay
  if measurement == nil then
    measurement = self.displayContext:measure(self.viewport.width, self.viewport.height)
  end
  local ratio = assert(measurement.pixelRatio)
  self.fieldPixelScale:resize(ref.height, ratio, ref.width)
  local physical = self.fieldPixelScale:resolvedScale()
  local candidateGrid = PixelScale.cover(self.viewport.worldViewport, physical, ratio)
  self.viewport.pixelGrid = candidateGrid
  self:configureCameraProjection(self.camera)
end

-- Re-apply the user's field-scale change to the camera projection.
function FieldRuntime:applyFieldPixelScaleChange()
  self:_updateCameraProjection()
end

-- The contextual two-choice presentation record shared by field draw and
-- fixed-tick pointer translation. Nil while no contextual prompt is open;
-- otherwise the provider selection plus the generated Yes/No labels. Draw
-- and input consume this one record so labels and geometry cannot drift.
---Returns nil while no contextual prompt is open or while presentation
---geometry is unavailable (no screen topology): pointer translation and
---draw share this one record, so an unpresentable choice disables both
---and the tick falls back to the pre-existing raw lane.
---@return { active: boolean, selectedIndex: integer, yesText: string, noText: string, frameIndex: integer? }|nil
function FieldRuntime:contextChoicePresentation()
  local provider = self.contextChoiceProvider
  if provider == nil then
    return nil
  end
  if self.screenTopology == nil then
    return nil
  end
  local status = provider:status()
  if status == nil then
    return nil
  end
  assert(status.selected == 0 or status.selected == 1, "contextual choice selection is outside the two choices")
  local dialogueHost = assert(
    self.scripts and self.scripts.dialogueHost,
    "contextual choice presentation requires the script dialogue host"
  )
  local options = dialogueHost:yesNoOptions()
  return {
    active = true,
    selectedIndex = status.selected,
    yesText = options.yesText,
    noText = options.noText,
    frameIndex = options.frameIndex,
  }
end

-- The one sizing owner for every field-attached interface surface: list
-- menus, contextual choices, dialogue, signposts, source windows and field
-- overlays. The geometry derives from the assigned bounds, the committed
-- menu policy and the measured framebuffer ratio -- never from the camera
-- magnification, so zooming the world leaves every interface surface put.
-- Integer mode fits the largest whole-pixel scale through the integer grid;
-- Fit mode fits the canonical reference cap inside the assigned bounds; a
-- surface with no complete integer fit falls back to the fractional fit.
---@param bounds LayoutGeometry.Rect the assigned host region for the surface
---@param authoredWidth integer the source width the surface is authored at
---@param authoredHeight integer the source height the surface is authored at
---@param verticalAnchor "center"|"top"|"bottom"? pins the frame vertically, defaults to center
---@return LayoutGeometry.Placement? nil while no usable region is measured
local function computeFieldUiPlacement(self, bounds, authoredWidth, authoredHeight, verticalAnchor)
  assert(type(bounds) == "table", "field interface placement requires its assigned bounds")
  assert(
    type(authoredWidth) == "number" and authoredWidth > 0 and authoredWidth == math.floor(authoredWidth),
    "field interface placement requires a positive integer authored width"
  )
  assert(
    type(authoredHeight) == "number" and authoredHeight > 0 and authoredHeight == math.floor(authoredHeight),
    "field interface placement requires a positive integer authored height"
  )
  local anchor = verticalAnchor or "center"
  assert(anchor == "center" or anchor == "top" or anchor == "bottom", "unknown field interface anchor")
  local measurement = self.presentationDisplay
  if measurement == nil then
    return nil
  end
  local ratio = assert(measurement.pixelRatio, "field interface placement needs its measured pixel ratio")
  local mode = measurement.menuScaleMode or "integer"
  local viewport = self.viewport
  local ref = viewport ~= nil and viewport.referenceFrame or nil
  if mode == "fit" then
    local maxHostScale = math.min(bounds.width / authoredWidth, bounds.height / authoredHeight)
    if ref ~= nil then
      maxHostScale = math.min(ref.width / authoredWidth, ref.height / authoredHeight)
    end
    if not (maxHostScale > 0) then
      return nil
    end
    return LayoutGeometry.centeredFit(bounds, authoredWidth, authoredHeight, {
      pixelRatio = ratio,
      maxScale = maxHostScale,
      verticalAnchor = anchor,
    })
  end
  ---@type ("center"|"top")?
  local fixedAnchor = nil
  if anchor == "center" then
    fixedAnchor = "center"
  elseif anchor == "top" then
    fixedAnchor = "top"
  end
  local placement
  if ref ~= nil then
    placement = PixelScale.placeFixed(bounds, authoredWidth, authoredHeight, {
      pixelRatio = ratio,
      preferredScale = math.max(
        1,
        math.floor(math.min(ref.width * ratio / authoredWidth, ref.height * ratio / authoredHeight))
      ),
      verticalAnchor = fixedAnchor,
    })
  else
    placement = PixelScale.placeFixed(bounds, authoredWidth, authoredHeight, {
      pixelRatio = ratio,
      verticalAnchor = fixedAnchor,
    })
  end
  if placement == nil then
    return LayoutGeometry.centeredFit(bounds, authoredWidth, authoredHeight, {
      pixelRatio = ratio,
      verticalAnchor = anchor,
    })
  end
  local crop = placement.crop
  if crop ~= nil and (crop.left ~= 0 or crop.right ~= 0 or crop.top ~= 0 or crop.bottom ~= 0) then
    return LayoutGeometry.centeredFit(bounds, authoredWidth, authoredHeight, {
      pixelRatio = ratio,
      verticalAnchor = anchor,
    })
  end
  if anchor == "bottom" then
    local bottom = math.floor((bounds.y + bounds.height) * ratio) / ratio
    placement.frame = {
      x = placement.frame.x,
      y = bottom - placement.frame.height,
      width = placement.frame.width,
      height = placement.frame.height,
    }
    placement.origin = { x = placement.frame.x, y = placement.frame.y }
    placement.clipRect =
      { x = placement.frame.x, y = placement.frame.y, width = placement.frame.width, height = placement.frame.height }
  end
  return placement
end

-- Bounded memo behind fieldUiPlacement: draws ask for the same few
-- placements every frame, so each distinct request resolves once per
-- measurement and reference frame. Entries compare the measured record and
-- every input that selects the placement by value.
local PLACEMENT_MEMO_LIMIT = 16

-- Resolves one attached-interface placement. The answer is shared and
-- read-only: callers never mutate it.
---@param bounds LayoutGeometry.Rect the assigned host region for the surface
---@param authoredWidth integer the source width the surface is authored at
---@param authoredHeight integer the source height the surface is authored at
---@param verticalAnchor "center"|"top"|"bottom"? pins the frame vertically, defaults to center
---@return LayoutGeometry.Placement? nil while no usable region is measured
function FieldRuntime:fieldUiPlacement(bounds, authoredWidth, authoredHeight, verticalAnchor)
  assert(type(bounds) == "table", "field interface placement requires its assigned bounds")
  local measurement = self.presentationDisplay
  local viewport = self.viewport
  local ref = viewport ~= nil and viewport.referenceFrame or nil
  local refWidth = ref ~= nil and ref.width or -1
  local refHeight = ref ~= nil and ref.height or -1
  local ratio = measurement ~= nil and measurement.pixelRatio or nil
  local mode = measurement ~= nil and measurement.menuScaleMode or nil
  local memo = self._placementMemo
  if memo == nil then
    memo = { count = 0, next = 1 }
    self._placementMemo = memo
  end
  for index = 1, memo.count do
    local entry = memo[index]
    if
      entry.measurement == measurement
      and entry.ratio == ratio
      and entry.mode == mode
      and entry.x == bounds.x
      and entry.y == bounds.y
      and entry.width == bounds.width
      and entry.height == bounds.height
      and entry.authoredWidth == authoredWidth
      and entry.authoredHeight == authoredHeight
      and entry.anchor == verticalAnchor
      and entry.refWidth == refWidth
      and entry.refHeight == refHeight
    then
      return entry.placement
    end
  end
  local placement = computeFieldUiPlacement(self, bounds, authoredWidth, authoredHeight, verticalAnchor)
  if measurement == nil then
    return placement
  end
  local slot = memo.next
  memo[slot] = {
    measurement = measurement,
    ratio = ratio,
    mode = mode,
    x = bounds.x,
    y = bounds.y,
    width = bounds.width,
    height = bounds.height,
    authoredWidth = authoredWidth,
    authoredHeight = authoredHeight,
    anchor = verticalAnchor,
    refWidth = refWidth,
    refHeight = refHeight,
    placement = placement,
  }
  memo.count = math.max(memo.count, slot)
  memo.next = slot % PLACEMENT_MEMO_LIMIT + 1
  return placement
end

-- The central 4:3 reference region and the zoom-independent interface scale
-- that list menus anchor in, with the measured ratio, the committed menu
-- policy and the resolved main-surface placement that draw and hit share.
---@return { bounds: { x: number, y: number, width: number, height: number }, preferredScale: integer, pixelRatio: number, menuScaleMode: string, mode: string, placement: LayoutGeometry.Placement? }
function FieldRuntime:menuPresentationContext()
  local viewport = assert(self.viewport, "menu presentation requires the field viewport")
  local bounds = assert(viewport.referenceFrame, "menu presentation requires the 4:3 reference frame")
  local measurement = self.presentationDisplay
  local ratio = 1
  local mode = "integer"
  if measurement ~= nil then
    ratio = assert(measurement.pixelRatio, "menu presentation needs its measured pixel ratio")
    mode = measurement.menuScaleMode or "integer"
  end
  local placement = self:fieldUiPlacement(bounds, 256, 192)
  local preferredScale = 1
  if placement ~= nil then
    preferredScale = math.max(1, math.floor(placement.pixelScale))
  end
  return {
    bounds = bounds,
    preferredScale = preferredScale,
    pixelRatio = ratio,
    menuScaleMode = mode,
    mode = mode,
    placement = placement,
  }
end

-- Presentation facts for the live choice host: the same bounds, dialogue
-- anchor, and zoom-independent interface scale the field draw uses for its
-- attached UI, with the measured ratio, the committed menu policy and the
-- resolved dialogue placement that draw and hit share.
---@return { topology: ScreenTopology, bounds: { x: number, y: number, width: number, height: number }, dialogueBox: { x: number, y: number, width: number, height: number }?, preferredScale: integer, pixelRatio: number, menuScaleMode: string, mode: string, placement: LayoutGeometry.Placement? }
function FieldRuntime:yesNoPresentationContext()
  local viewport = assert(self.viewport, "choice presentation requires the field viewport")
  local bounds = viewport.worldViewport
  if type(bounds) ~= "table" or type(bounds.width) ~= "number" or type(bounds.height) ~= "number" then
    bounds = viewport.referenceFrame
  end
  if type(bounds) ~= "table" or type(bounds.width) ~= "number" or type(bounds.height) ~= "number" then
    bounds = {
      x = 0,
      y = 0,
      width = assert(self.viewportWidth, "choice presentation requires viewport dimensions"),
      height = assert(self.viewportHeight, "choice presentation requires viewport dimensions"),
    }
  end
  local measurement = self.presentationDisplay
  local ratio = 1
  local mode = "integer"
  if measurement ~= nil then
    ratio = assert(measurement.pixelRatio, "choice presentation needs its measured pixel ratio")
    mode = measurement.menuScaleMode or "integer"
  end
  local dialogueBox
  local preferredScale = 1
  local placement
  if assert(self.dialogue, "choice presentation requires the dialogue controller"):isModal() then
    local manifestPlacement = assert(self.uiManifest).dialogueFrames.continueCursor.placement
    local strip = self:fieldUiPlacement(bounds, 256, 48, "bottom")
    if strip ~= nil then
      dialogueBox = DialoguePresentationLayout.compute(bounds, {
        placement = strip,
        cursorPlacement = manifestPlacement,
      }).outerRect
      placement = strip
      preferredScale = math.max(1, math.floor(strip.pixelScale))
    end
  else
    placement = self:fieldUiPlacement(bounds, 256, 192)
    if placement ~= nil then
      preferredScale = math.max(1, math.floor(placement.pixelScale))
    end
  end
  return {
    topology = assert(self.screenTopology, "choice presentation requires the screen topology"),
    bounds = bounds,
    dialogueBox = dialogueBox,
    preferredScale = preferredScale,
    pixelRatio = ratio,
    menuScaleMode = mode,
    mode = mode,
    placement = placement,
  }
end

-- Presentation geometry sync owned by the runtime: the viewport and menu
-- host geometry, the new screen topology, the complete measured display,
-- and the camera projection update together. FieldState calls this exactly
-- once per structural presentation-geometry change.
---@param width integer
---@param height integer
---@param screenTopology ScreenTopology
function FieldRuntime:resizePresentation(width, height, screenTopology)
  self.screenTopology = screenTopology
  self._displayTopology = screenTopology
  self.presentationDisplay = self.displayContext:measure(width, height)
  local selected = ApplicationLayout.selectSurfaces(self.presentationDisplay)
  local bounds = assert(selected.primary.usableBounds, "field presentation needs usable world bounds")
  self.viewport:resize(width, height, bounds)
  self.menuHost:resize(width, height)
  self.menuHost:setScreenTopology(screenTopology)
  self.yesNoHost:resize(width, height)
  self.yesNoHost:setScreenTopology(screenTopology)
  self:_updateCameraProjection()
  if self.martHost then
    self.martHost:refreshPresentation()
  end
end

-- The one teardown path shared by reset and dispose: release every owned
-- collaborator exactly once and clear every owned field, so a later release
-- call is a no-op. Disposing the dialogue first is deliberate -- a half-open
-- dialogue must never be persisted, so dispose() saves against a cancelled
-- dialogue -- and the field clearing means reset never leaves a hand-picked
-- subset behind for its re-boot.
---@return table<string, number> wall milliseconds per synchronous boot phase, in execution order
function FieldRuntime:bootTimings()
  local out = {}
  for _, name in ipairs({
    "loadRuntimeAssets",
    "loadInitialWorld",
    "composeTransitions",
    "composeFieldUi",
    "composeFieldServices",
    "startFieldSession",
  }) do
    if self.bootPhaseTimings ~= nil and self.bootPhaseTimings[name] ~= nil then
      out[name] = self.bootPhaseTimings[name]
    end
  end
  return out
end

function FieldRuntime:_releaseAll()
  local applicationFailure = nil
  if self.assetNeeds then
    self.assetNeeds:dispose()
  end
  if self.celebiTimeTravelScene then
    self.celebiTimeTravelScene:abort()
    self.celebiTimeTravelScene = nil
  end
  if self.session then
    self.session:dispose()
  end
  if self.battleCoordinator then
    self.battleCoordinator:dispose()
    self.battleCoordinator = nil
  end
  if self.propAnimations then
    self.propAnimations:clear()
  end
  -- A source floor box outlives the script that showed it, so field teardown
  -- releases whatever is still open exactly once.
  if self.scripts ~= nil and self.scripts.floorWindow ~= nil then
    self.scripts.floorWindow:dispose()
  end
  if self.overworld then
    self.overworld:dispose()
  end
  if self.blackoutFlow then
    self.blackoutFlow:dispose()
  end
  if self.transition then
    -- A covered transition still staging its destination window owns cell tasks
    -- and decoded leases: teardown releases them through the same owner that
    -- would release a resolved-but-uncommitted swap.
    if type(self.transition.releaseDestinationStage) == "function" then
      self.transition:releaseDestinationStage()
    end
    self:_disposePreparedSwap(self.transition.resolution, self.transition.prepared)
  end
  self.menuComposer:releaseModalHosts()
  if self.martHost then
    self.martHost:dispose()
  end
  -- The bank transfer and its transient savings window are field-transient:
  -- a half-open amount screen never outlives the field.
  if self.bankHost then
    self.bankHost:dispose()
  end
  if self.savingsBox then
    self.savingsBox:dispose()
  end
  if self.pcApplicationHost then
    self.pcApplicationHost:dispose()
  end
  if self.pokemonCareHost ~= nil then
    self.pokemonCareHost:dispose()
    self.pokemonCareHost = nil
  end
  self._pokemonCarePresentation, self._pokemonCareBindingId = nil, nil
  if self.easyChatScriptHost ~= nil then
    self.easyChatScriptHost:dispose()
  end
  if self.safariAreaCustomizerScriptHost ~= nil then
    self.safariAreaCustomizerScriptHost:dispose()
  end
  if self.safariDecorationScriptHost ~= nil then
    self.safariDecorationScriptHost:dispose()
  end
  if self.voltorbFlipScriptHost ~= nil then
    -- The host returns its child's first cleanup failure instead of
    -- raising: capture it here and return it after every other
    -- independent disposal below has run, so the caller surfaces it
    -- (appended to any primary boot failure) rather than losing it.
    -- The Alph application hosts answer the same contract; the
    -- first failure across them wins.
    applicationFailure = self.voltorbFlipScriptHost:dispose()
  end
  if self.alphInscriptionHost ~= nil then
    local failure = self.alphInscriptionHost:dispose()
    applicationFailure = applicationFailure or failure
  end
  if self.photoCaptureHost ~= nil then
    local failure = self.photoCaptureHost:dispose()
    applicationFailure = applicationFailure or failure
  end
  if self.alphPuzzleHost ~= nil then
    local failure = self.alphPuzzleHost:dispose()
    applicationFailure = applicationFailure or failure
  end
  if self.unownReportHost ~= nil then
    local failure = self.unownReportHost:dispose()
    applicationFailure = applicationFailure or failure
  end
  if self.kurtBoxHost then
    self.kurtBoxHost:dispose()
  end
  if self.moneyBox then
    -- The transient source money window is field presentation state: close
    -- it so no window outlives the field that opened it.
    self.moneyBox:dispose()
  end
  if self.pointsBox then
    -- The transient points window belongs to the same presentation lifetime.
    self.pointsBox:dispose()
  end
  if self.pcTerminal then
    self.pcTerminal:releaseEffect()
  end
  self.pcApplicationHost, self.pcTerminal = nil, nil
  self.easyChatScriptHost = nil
  self.safariAreaCustomizerScriptHost = nil
  self.safariDecorationScriptHost = nil
  self.voltorbFlipScriptHost = nil
  self.alphInscriptionHost = nil
  self.photoCaptureHost = nil
  self.alphPuzzleHost = nil
  self.unownReportHost = nil
  self.martHost = nil
  self.kurtBoxHost = nil
  self.moneyBox = nil
  self.pointsBox = nil
  self.applications = nil
  self.displayContext, self.presentationDisplay, self.presentationOverrides = nil, nil, nil
  self._displayTopology = nil
  self.mapNameBanner = nil
  self.shortcutSlide = nil
  if self.messageProvider then
    self.messageProvider:dispose()
  end
  self.messageProvider = nil
  if self.residency then
    self.residency:dispose()
  end
  self.residency = nil
  if self.rocketHideoutEffects then
    self.rocketHideoutEffects:unbind()
  end
  self.rocketHideoutEffects = nil
  if self.lighthouseLightUp then
    self.lighthouseLightUp:dispose()
  end
  self.lighthouseLightUp = nil
  if self.trainerEncounter then
    self.trainerEncounter:dispose()
  end
  if self.session ~= nil and type(self.session.setTrainerSightClaim) == "function" then
    pcall(self.session.setTrainerSightClaim, self.session, nil)
  end
  self.trainerEncounter = nil
  if self.gymMechanism then
    self.gymMechanism:unbind()
  end
  self.gymMechanism = nil
  self.gymMechanismGeometry = nil
  self.gymMechanismState = nil
  self.followingMonState = nil
  self.pokewalkerState = nil
  if self.followingMon then
    self.followingMon:dispose()
  end
  self.followingMon = nil
  if self.followingMonTransition then
    self.followingMonTransition:dispose()
  end
  self.followingMonTransition = nil
  if self.pokemonCenterHeal then
    self.pokemonCenterHeal:dispose()
  end
  self.pokemonCenterHeal, self.pokemonCenterHealDefinition = nil, nil
  self.starterBalls = nil
  self.followerTransitionDefinition = nil
  if self.actors then
    self.actors:dispose()
  end
  self.playerVisual = nil
  if self.actorAssets then
    local dispose = assert(self.actorAssets.dispose, "field actor assets dispose operation is required")
    dispose(self.actorAssets)
  end
  if self.physicalCoverage then
    self.physicalCoverage:release()
  end
  if self.preparedCoverage then
    self.preparedCoverage:release()
    self.preparedCoverage = nil
  end
  -- The field-owned audio composition is disposed as a whole: the sink stops,
  -- the mixer returns every physical voice's sample acquisition, then the
  -- provider's active records are released -- all before the map, GPU and
  -- message borrowers below. The shared preparation queue and its resident
  -- bytes belong to the selected runtime and stay alive.
  if self.audioComposition then
    self.audioComposition:dispose()
    self.audioComposition = nil
  end
  if self.mapLoader then
    self.mapLoader:release()
  end
  -- The session image owner is disposed after every scene and actor lease
  -- has been returned through the releases above, but before the
  -- preparation worker is joined below.
  if self.imageAssets then
    self.imageAssets:dispose()
  end
  self.imageAssets = nil
  -- The preparation worker is released after every presentation scene
  -- consumer and pending task above, so no outstanding prepared token can
  -- outlive its queue.
  -- The selected preparation queue and its decoded owner belong to the
  -- selected runtime; field teardown releases only this runtime's own image
  -- owner above and drops the borrowed references here.
  self.assetPreparation = nil
  self.decoded = nil
  self.acquireSource = nil
  self.actors, self.actorAssets, self.mapLoader = nil, nil, nil
  self.audio, self.audioSink, self.audioComposition, self.mapMusicDayNight = nil, nil, nil, nil
  self._predictionDriver = nil
  self.session, self.saveStore, self.scripts = nil, nil, nil
  self.transition, self.camera, self.player, self.runtimeMap, self.physicalCoverage = nil, nil, nil, nil, nil
  self.preparedCoverage = nil
  self.fieldTerrainEffectController = nil
  self.fieldReflections = nil
  self.fieldEffectAssets = nil
  self.fieldEntranceIndicator, self.fieldEntranceIndicatorAsset = nil, nil
  self.fieldEmoteModels = nil
  self.followerReactionTicks = nil
  self.viewport, self.input, self.menuHost = nil, nil, nil
  self.yesNoHost = nil
  self.auxiliaryFieldUi, self.contextChoiceProvider, self.interactionResolver = nil, nil, nil
  self.eventState, self.avatar, self.actorConfig, self.playerData = nil, nil, nil, nil
  self.playerAvatar = nil
  self.windowStyles, self.uiManifest, self.fontDef, self.weatherCatalog = nil, nil, nil, nil
  self.monCatalog, self.monLanguage, self.monService = nil, nil, nil
  self.monPicture = nil
  if self.legendEventScene ~= nil then
    self.legendEventScene:cancel("the field retired")
  end
  self.legendEventScene = nil
  self.easyChatCatalog, self.easyChatState = nil, nil
  self._easyChatPreparation, self._easyChatBindingId = nil, nil
  self._safariAreaCustomizerPreparation, self._safariAreaCustomizerBindingId = nil, nil
  self._safariDecorationPreparation, self._safariDecorationBindingId = nil, nil
  self._voltorbFlipPreparation, self._voltorbFlipBindingId = nil, nil
  self._alphInscriptionPreparation, self._alphInscriptionBindingId = nil, nil
  self._photoCapturePreparation, self._photoCaptureBindingId = nil, nil
  self._alphPuzzlePreparation, self._alphPuzzleBindingId = nil, nil
  self._unownReportPreparation, self._unownReportBindingId = nil, nil
  self._berryPotsPreparation, self._berryPotsBindingId = nil, nil
  self.pokedexCatalog, self.dexKnowledge, self.gameStats = nil, nil, nil
  self.berryPots = nil
  self.bagService, self.bagCursor = nil, nil
  self.martService = nil
  self.dailyEvents = nil
  self.bankHost, self.savingsBox = nil, nil
  self.mailbox, self.photoAlbum, self.sysInfo = nil, nil, nil
  self.safariZone = nil
  self.safariScriptHost = nil
  self.bugContest, self.bugContestScriptHost = nil, nil
  self._contestTimeoutClaimed = nil
  self._safariBallsOutQueued = nil
  self.pokeathlonSave = nil
  self.pokeathlonTeams = nil
  self.hallOfFame = nil
  self.fieldPoison, self.poisonEffect, self.poisonCure = nil, nil, nil
  self.fieldFriendship = nil
  self.daycare, self.daycareState, self.careCatalog, self.npcTrade, self.moveTutor = nil, nil, nil, nil, nil
  self.battlePoints = nil
  self.battleFrontierRecords = nil
  if self.pokegear ~= nil then
    self.pokegear:dispose()
  end
  self.pokegear = nil
  self.pokegearApplications = nil
  self.incomingCalls = nil
  self.pokegearManifest, self.pokegearCatalog = nil, nil
  self._outbreakOptions = nil
  self._radioAudioBindingRecord, self._radioAudioBinding = nil, nil
  self.pokegearState, self.pokegearRandom, self.pokegearCalendar = nil, nil, nil
  self.martStockResolver = nil
  self.itemCatalog = nil
  self.followerInteractionCatalog = nil
  self.starterProvider, self.starterChoice, self.monNaming = nil, nil, nil
  self.partySelection = nil
  self.partyMenu, self.menuLaneWarps = nil, nil
  return applicationFailure
end

-- End the state's lifetime: persist the field session if one is live, then
-- release every owned resource exactly once through the shared teardown. This
-- is the single general disposal hook invoked by App on both state
-- replacement and application shutdown; clearing the capture-bearing fields
-- in the teardown makes a repeat call a no-op rather than a second save.
function FieldRuntime:dispose()
  -- A half-open dialogue must never be persisted; disposal cancels it cleanly
  -- before the capture (and releases it once, before the shared teardown).
  if self.dialogue then
    self.dialogue:dispose()
    self.dialogue = nil
  end
  -- The same transient gate applies to the signpost: a presented window is
  -- cancelled before the save attempt, never persisted.
  if self.signpost then
    self.signpost:dispose()
    self.signpost = nil
  end
  -- The application host owns the other transient modal (the Start Menu, an
  -- application fade, or a child application).
  if self.applicationHost then
    self.applicationHost:dispose()
  end
  if self.pcApplicationHost then
    self.pcApplicationHost:dispose()
  end
  if self.easyChatScriptHost ~= nil then
    self.easyChatScriptHost:dispose()
    self.easyChatScriptHost = nil
  end
  if self.safariAreaCustomizerScriptHost ~= nil then
    self.safariAreaCustomizerScriptHost:dispose()
    self.safariAreaCustomizerScriptHost = nil
  end
  if self.safariDecorationScriptHost ~= nil then
    self.safariDecorationScriptHost:dispose()
    self.safariDecorationScriptHost = nil
  end
  local applicationFailure = nil
  if self.alphInscriptionHost ~= nil then
    applicationFailure = self.alphInscriptionHost:dispose()
    self.alphInscriptionHost = nil
  end
  if self.photoCaptureHost ~= nil then
    local failure = self.photoCaptureHost:dispose()
    applicationFailure = applicationFailure or failure
    self.photoCaptureHost = nil
  end
  if self.alphPuzzleHost ~= nil then
    local failure = self.alphPuzzleHost:dispose()
    applicationFailure = applicationFailure or failure
    self.alphPuzzleHost = nil
  end
  if self.unownReportHost ~= nil then
    local failure = self.unownReportHost:dispose()
    applicationFailure = applicationFailure or failure
    self.unownReportHost = nil
  end
  self._safariAreaCustomizerPreparation, self._safariAreaCustomizerBindingId = nil, nil
  self._safariDecorationPreparation, self._safariDecorationBindingId = nil, nil
  self._alphInscriptionPreparation, self._alphInscriptionBindingId = nil, nil
  self._photoCapturePreparation, self._photoCaptureBindingId = nil, nil
  self._alphPuzzlePreparation, self._alphPuzzleBindingId = nil, nil
  self._unownReportPreparation, self._unownReportBindingId = nil, nil
  self._berryPotsPreparation, self._berryPotsBindingId = nil, nil
  self.safariObjectData = nil
  if self.voltorbFlipScriptHost ~= nil then
    local failure = self.voltorbFlipScriptHost:dispose()
    applicationFailure = applicationFailure or failure
    self.voltorbFlipScriptHost = nil
  end
  if self.pcTerminal then
    self.pcTerminal:releaseEffect()
  end
  -- The starter choice is the script-owned transient modal: an open choice
  -- releases its controller and portrait resources, never the candidates
  -- the task owns.
  -- The script party host is the script-owned transient modal: an open
  -- selection releases its screen, never the live party it observed.
  if self.partySelection then
    self.partySelection:dispose()
  end
  -- The menu composition owns the field-move runtime: cancel owned
  -- pending/active work exactly once; borrowed services stay live for
  -- the remaining teardown below.
  if self.partyMenu then
    self.partyMenu.dispose()
  end
  if self.starterChoice then
    self.starterChoice:dispose()
  end
  if self.monNaming then
    self.monNaming:dispose()
  end
  local teardownFailure = self:_releaseAll()
  local failure = applicationFailure or teardownFailure
  if failure ~= nil then
    error(failure, 0)
  end
end

return FieldRuntime
