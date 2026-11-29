-- Owns field save capture and publication coordination for one runtime.

local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldAudioSave = require("libs.hgss.src.audio.FieldAudioSave")
local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
local EncounterSave = require("libs.hgss.src.save.EncounterSave")
local FieldPoisonSave = require("libs.hgss.src.save.FieldPoisonSave")
local GameSave = require("libs.hgss.src.save.GameSave")
local ScriptSave = require("libs.script.src.ScriptSave")

---@class FieldSaveCoordinator
---@field runtime FieldRuntime
local FieldSaveCoordinator = {}
FieldSaveCoordinator.__index = FieldSaveCoordinator

---@param runtime FieldRuntime
---@return FieldSaveCoordinator
function FieldSaveCoordinator.new(runtime)
  return setmetatable({ runtime = runtime }, FieldSaveCoordinator)
end

---@param session FieldSession
---@param allowMenu boolean
---@return boolean
local function canCapture(session, allowMenu)
  return session
    and session.player
    and session.player.motion == "idle"
    and (not session.transition or session.transition.phase == FieldTransition.PHASES.idle)
    and not session.mapEntryController:isActive()
    and (not session.dialogue or not session.dialogue:isModal())
    and (not session.signpost or not session.signpost:isModal())
    and (
      not session.applicationHost
      or not session.applicationHost:isActive()
      or (allowMenu and session.applicationHost:status().phase == FieldApplicationHost.PHASES.menu)
    )
end

-- The composed mart host plugs its modal lifecycle into this owner. No host
-- is manufactured here; until one is composed, ordinary capture rules
-- decide whether the field is stable.
local function hostIsActive(runtime)
  local host = runtime.martHost
  return host ~= nil and host:isActive()
end

-- The battle-lifetime save gate: an owned battle denies capture from
-- launch acquisition through every completion subflow, and a prepared but
-- unconsumed encounter denies it the same way. Only the stable field
-- return re-enables capture; a cancelled battle without publication keeps
-- the gate closed.
---@class BattleSaveGate
---@field canSave fun(self: BattleSaveGate): boolean, table<string, unknown>?

---@param runtime table<string, unknown>
---@return string? busy reason, or nil when no battle owns the field
local function battleBusyReason(runtime)
  local coordinator = runtime.battleCoordinator
  local battle = coordinator:activeBattle() --[[@as BattleSaveGate?]]
  if battle ~= nil then
    local saveable, reason = battle:canSave()
    if not saveable then
      local phase = (type(reason) == "table" and reason.phase) or "battle"
      return "Save deferred: battle " .. tostring(phase) .. " owns the field"
    end
  end
  if runtime.pendingEncounterId ~= nil then
    return "Save deferred: a prepared encounter owns the field"
  end
  -- An admitted battle launch owns the field from cover through battle,
  -- settlement, restoration, and reveal: no shutdown or manual save may
  -- publish a half-battle field record before the safe field returns.
  if coordinator:hasLaunch() then
    return "Save deferred: a battle launch owns the field"
  end
  return nil
end

---@param self FieldSaveCoordinator
---@param allowMenu boolean
---@param endingOwner boolean? the ending's own publication path
---@return table<string, unknown>?, string|table<string, unknown>?
function FieldSaveCoordinator:_capture(allowMenu, endingOwner)
  local runtime = self.runtime
  -- The League ending owns the field from its first source tick until it
  -- publishes or the application closes: no ordinary capture may describe its
  -- half-applied world. The ending's own transaction is the one caller that
  -- captures while it runs.
  local gameClear = runtime.gameClear
  if endingOwner ~= true and gameClear ~= nil and gameClear:isActive() then
    return nil, "Save deferred: the League ending owns the field"
  end
  local pcHost = runtime.pcApplicationHost
  if pcHost ~= nil and pcHost:isActive() then
    return nil, "Save deferred: a PC application is active"
  end
  -- The script-owned word editor owns the field from its leave through
  -- its fade: the child stays open until the task publishes, so the live
  -- child alone gates the whole transaction.
  local easyChatHost = runtime.easyChatScriptHost
  if easyChatHost ~= nil and easyChatHost:isActive() then
    return nil, "Save deferred: a word editor is active"
  end
  -- A claimed hatch owns the field from the committed step that converted the
  -- egg until its receipt published: the converted mon, the spent statistic and
  -- the unfinished memo must never compose a record that describes neither
  -- state. The care host extends that denial across its child's own lifetime.
  local daycare = runtime.daycare
  if daycare ~= nil and daycare:activeHatch() ~= nil then
    return nil, "Save deferred: an egg hatch is in progress"
  end
  local careHost = runtime.pokemonCareHost
  if careHost ~= nil and not careHost:isStableForSave() then
    return nil, "Save deferred: a Pokemon care application is active"
  end
  -- The composed companion feature denies capture while its script host
  -- holds the feature lease (an accepted or staged call, a town-map
  -- open, or a pending terminal result): live controllers and staged
  -- rewards never serialize, while durable facts (contacts, triggers,
  -- markings, tuning) ride the normal snapshot below. Closing the
  -- application re-enables capture; the denial never touches the prior
  -- save.
  local gear = runtime.pokegear
  if gear ~= nil then
    local host = gear.scriptHost
    if host ~= nil and host.isStableForSave ~= nil and host:isStableForSave() ~= true then
      return nil, "Save deferred: a companion application is active"
    end
  end
  local battleReason = battleBusyReason(runtime)
  if battleReason ~= nil then
    return nil, battleReason
  end
  -- A pending or active field operation denies capture before any
  -- publication starts: the world is mid-mutation and the record would
  -- describe neither the before nor the after state. Runtimes without
  -- the menu composition predate this gate and keep their old boundary.
  local menu = runtime.partyMenu
  if
    type(menu) == "table"
    and type(menu.fieldMoves) == "table"
    and type(menu.fieldMoves.isBusy) == "function"
    and menu.fieldMoves:isBusy()
  then
    return nil, "Save deferred: a field operation is pending or active"
  end
  -- A live gym transport owns the player, the follower presentation and a
  -- source sound sequence: it publishes no record until its arrival stop.
  local gymMechanism = runtime.gymMechanism
  if gymMechanism ~= nil and not gymMechanism:isStableForSave() then
    return nil, "Save deferred: a gym transport is active"
  end
  -- A live Rocket hideout effect owns a presented model, the alarm overlay and
  -- a source sound: it publishes no record until its own script released it.
  local rocket = runtime.rocketHideoutEffects
  if rocket ~= nil and not rocket:isStableForSave() then
    return nil, "Save deferred: a Rocket hideout effect is active"
  end
  -- A running legend scene owns presented models, a screen cover and a
  -- child-script handoff: capture while it runs would describe a field
  -- whose scene has not returned control. The scene's own predicate owns
  -- this boundary; settled scenes capture normally. The ending's own
  -- detached checkpoint bypasses this gate like it bypasses the League
  -- ownership gate.
  if endingOwner ~= true then
    local legend = runtime.legendEventScene
    if legend ~= nil and legend.isStableForSave ~= nil and not legend:isStableForSave() then
      return nil, "Save deferred: a legend event scene is active"
    end
  end
  if not canCapture(runtime.session, allowMenu == true) then
    return nil, "Save deferred: movement, transition, map entry, or modal state is active"
  end
  if hostIsActive(runtime) then
    return nil, "Save deferred: a mart transaction is active"
  end
  -- The bank owns the field from its amount screen's open until the transfer
  -- closes: a record captured inside it could describe a half-published move.
  local bankHost = runtime.bankHost
  if bankHost ~= nil and bankHost:isActive() then
    return nil, "Save deferred: a bank transfer is active"
  end
  local kurtBoxHost = runtime.kurtBoxHost
  if kurtBoxHost ~= nil and kurtBoxHost:isActive() then
    return nil, "Save deferred: Kurt's Apricorn selector is active"
  end
  -- A live trainer sight/approach owns transient slots no snapshot restores:
  -- capture is denied while the engagement holds them, exactly like the
  -- gym/legend/care owners. An active trainer battle stays under the battle
  -- gate; this gate covers sight, approach and the trainer scene itself.
  local trainerEncounter = runtime.trainerEncounter
  if trainerEncounter ~= nil and not trainerEncounter:isStableForSave() then
    return nil, "Save deferred: a trainer engagement is active"
  end
  if runtime.playerAvatar and not runtime.playerAvatar:isStableForSave() then
    return nil, "Save deferred: avatar transition state is not stable"
  end

  local session = runtime.session
  local player = session.player
  local runtimeMap = session.currentMap
  assert(type(runtimeMap.terrainDependencyHash) == "string", "runtime map terrain dependency identity required")

  local world = runtime.scripts.worldState:capture(runtime.actors:captureObjects())
  local weatherState = runtimeMap --[[@as table]]
  local snapshot = {
    schema = GameSave.SCHEMA,
    saveId = runtime.saveId,
    versionId = runtime.versionId,
    mapId = runtimeMap.mapId,
    fieldX = player.fieldX,
    fieldZ = player.fieldZ,
    worldY = player.worldY,
    surfaceId = player.surfaceId,
    terrainDependencyHash = runtimeMap.terrainDependencyHash,
    facing = player.facing,
    weatherId = assert(weatherState.effectiveWeatherId, "active runtime weather is required"),
    playTimeSeconds = runtime.playTime:seconds(),
    playerData = runtime.playerData,
    fieldTravel = assert(runtime.fieldTravel, "field runtime has no travel state"):capture(),
    fashionCase = assert(runtime.fashionCase, "field runtime has no Fashion Case state"):capture(),
    world = world,
    scripts = ScriptSave.capture(runtime.scripts.scheduler, session.tick),
    auxiliaryUi = runtime.auxiliaryFieldUi:capture(),
    audio = FieldAudioSave.capture(runtime.audio),
    mons = runtime.monService:capture(),
    bag = runtime.bagService:capture(),
    mart = assert(runtime.martService, "field runtime has no mart service"):capture(),
    sysInfo = assert(runtime.sysInfo, "field runtime has no sysInfo state"):capture(),
    hallOfFame = assert(runtime.hallOfFame, "field runtime has no Hall of Fame history"):capture(),
    mailbox = assert(runtime.mailbox, "field runtime has no mailbox"):capture(),
    photoAlbum = assert(runtime.photoAlbum, "field runtime has no photo album"):capture(),
    fieldPoison = FieldPoisonSave.capture(assert(runtime.fieldPoison, "field runtime has no poison counter")),
    daycare = assert(runtime.daycare, "field runtime has no Day Care state"):capture(),
    battlePoints = assert(runtime.battlePoints, "field runtime has no Battle Point wallet"):capture(),
    encounters = EncounterSave.capture(assert(runtime.roamerState, "field runtime has no roamer state")),
    pokedex = assert(runtime.dexKnowledge, "field runtime has no dex knowledge"):bucket(),
    gameStats = assert(runtime.gameStats, "field runtime has no game stats"):bucket(),
    easyChat = assert(runtime.easyChatState, "field runtime has no word state"):capture(),
    gymmick = assert(runtime.gymMechanism, "field runtime has no gym mechanism"):capture(),
    followingMon = assert(runtime.followingMonState, "field runtime has no follower inhibit state"):capture(),
  }
  -- The runtime-owned companion bucket rides alongside the existing
  -- domains. The owner is required: capture never manufactures a default
  -- bucket, and the live draw streams merge into the detached capture so
  -- saving advances neither stream nor revision.
  local gearOwner = assert(runtime.pokegearState, "field runtime has no companion state")
  local gearBucket = gearOwner:capture()
  if runtime.pokegearRandom ~= nil then
    gearBucket.random = runtime.pokegearRandom:capture()
  end
  snapshot.pokegear = gearBucket
  if runtime.playerAvatar then
    snapshot.avatar = runtime.playerAvatar:capture()
  end

  return snapshot
end

---@param self FieldSaveCoordinator
---@param allowMenu boolean
---@return table<string, unknown>?, string|table<string, unknown>?
function FieldSaveCoordinator:capture(allowMenu)
  return self:_capture(allowMenu, false)
end

-- The ending's own one-shot candidate: the same settled capture, taken while
-- the ending owns the field because the ending is its requester.
---@return table<string, unknown>?, string|table<string, unknown>?
function FieldSaveCoordinator:captureEndingCandidate()
  return self:_capture(false, true)
end

---@param self FieldSaveCoordinator
---@return table<string, unknown>?, string|table<string, unknown>?
function FieldSaveCoordinator:captureManual()
  local runtime = self.runtime
  if not canCapture(runtime.session, true) then
    return nil, "Save deferred: the field is not stable"
  end
  return self:capture(true)
end

function FieldSaveCoordinator:save()
  local runtime = self.runtime
  assert(runtime.saveStore, "manual Save requires a save store")
  -- Keep this call on the runtime facade so test/runtime subclasses may
  -- replace the menu-specific capture policy without owning persistence.
  local record, reason = runtime:_captureManualSaveFromMenu()
  assert(record, reason)
  if runtime.savePublished then
    runtime.saveStore:save(record)
  else
    runtime.saveStore:publishFirst(record)
    runtime.savePublished = true
  end
end

return FieldSaveCoordinator
