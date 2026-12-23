-- Owns field save capture and publication coordination for one runtime.

local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldAudioSave = require("libs.hgss.src.audio.FieldAudioSave")
local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
local EncounterSave = require("libs.hgss.src.save.EncounterSave")
local FieldPoisonSave = require("libs.hgss.src.save.FieldPoisonSave")
local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")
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

-- The contest-session save gate: a live bug-contest session owns a
-- deliberately reduced party, so no capture may describe it as normal
-- play. The gate reads the one explicit transient owner slot the
-- field composition binds and asks that owner whether it is live;
-- finished or cancelled sessions capture normally again. A bound
-- owner that does not answer the predicate is malformed composition
-- and fails closed instead of permitting a reduced-roster capture.
---@param runtime table<string, unknown>
---@return string? busy reason naming the contest, or nil when no live session owns the field
local function contestBusyReason(runtime)
  local session = runtime.bugContest
  if session == nil then
    return nil
  end
  if type(session) ~= "table" or type(session.isActive) ~= "function" then
    return "Save deferred: a bug contest session owns the field"
  end
  if session:isActive() == true then
    return "Save deferred: a bug contest session owns the field"
  end
  return nil
end

-- The safari-visit save gate: a live visit owns transient counters
-- (balls, steps, visit identity) that the saved bucket deliberately
-- does not carry, so no capture may describe a visit in progress as
-- ordinary play. The visit ends through the zone owner before a
-- stable capture can resume; a bound owner that does not answer
-- the predicate is malformed composition and fails closed, never
-- a silent ordinary-play record.
---@param runtime table<string, unknown>
---@return string? busy reason naming the safari visit, or nil when no live visit owns the field
local function safariBusyReason(runtime)
  local zone = runtime.safariZone
  if zone == nil then
    return nil
  end
  if type(zone) ~= "table" or type(zone.isActive) ~= "function" then
    return "Save deferred: a safari visit owns the field"
  end
  if zone:isActive() == true then
    return "Save deferred: a safari visit owns the field"
  end
  return nil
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
  local coordinator = assert(runtime.battleCoordinator, "the field save gate requires the battle coordinator")
  local battle = coordinator:activeBattle() --[[@as BattleSaveGate?]]
  if battle ~= nil then
    local saveable, reason = battle:canSave()
    if not saveable then
      local phase = (type(reason) == "table" and reason.phase) or "battle"
      return "Save deferred: battle " .. tostring(phase) .. " owns the field"
    end
  end
  -- An admitted battle launch owns the field from cover through battle,
  -- settlement, restoration, and reveal: no shutdown or manual save may
  -- publish a half-battle field record before the safe field returns.
  if coordinator:hasLaunch() then
    return "Save deferred: a battle launch owns the field"
  end
  if runtime.pendingEncounterId ~= nil then
    return "Save deferred: a prepared encounter owns the field"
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
  -- The area customizer owns the field the same way until its task
  -- publishes: no save may capture a half-edited draft transition.
  local safariCustomizerHost = runtime.safariAreaCustomizerScriptHost
  if safariCustomizerHost ~= nil and safariCustomizerHost:isActive() then
    return nil, "Save deferred: a safari area customizer is active"
  end
  -- The script-owned card game owns the field from its leave through
  -- the invoking script's restore: the live child gates the game
  -- itself, and world presence (below) gates the interval after the
  -- child closes but before the scheduler resumes the script's
  -- restore, so no checkpoint describes a transient board or an
  -- absent overworld.
  local voltorbFlipHost = runtime.voltorbFlipScriptHost
  if voltorbFlipHost ~= nil and voltorbFlipHost:isActive() then
    return nil, "Save deferred: a card game is active"
  end
  -- Authoritative world presence is part of admission, not inferred
  -- from any transient modal handle: every script-owned leave
  -- (editor, card game, legend handoff) stays uncapturable until its
  -- restore lands, and a failed lifecycle refuses permanently
  -- instead of describing a world that is not there.
  local overworld = runtime.overworld
  if overworld ~= nil and not overworld:isStableForSave() then
    return nil, "Save deferred: the overworld is not present"
  end
  -- The inscription overlay owns the field the same way while it blocks:
  -- no save may capture mid-overlay, nor during the owning script's
  -- post-overlay tail before its foreground releases.
  local alphInscriptionHost = runtime.alphInscriptionHost
  if alphInscriptionHost ~= nil then
    local scheduler = runtime.session and runtime.session.scriptScheduler or nil
    local blocked = type(alphInscriptionHost.blocksSave) == "function" and alphInscriptionHost:blocksSave(scheduler)
      or alphInscriptionHost:isActive()
    if blocked then
      return nil, "Save deferred: an alph inscription is active"
    end
  end
  -- The photographer capture owns the field the same way while it
  -- blocks: no save may capture mid-exposure or during the owning
  -- script's post-photo return tail before its foreground releases.
  local photoCaptureHost = runtime.photoCaptureHost
  if photoCaptureHost ~= nil then
    local scheduler = runtime.session and runtime.session.scriptScheduler or nil
    local blocked = type(photoCaptureHost.blocksSave) == "function" and photoCaptureHost:blocksSave(scheduler)
      or photoCaptureHost:isActive()
    if blocked then
      return nil, "Save deferred: a photographer capture is active"
    end
  end
  -- The picture puzzle owns the field the same way while it blocks:
  -- no save may capture mid-puzzle, nor during the owning script's
  -- post-puzzle tail before its foreground releases.
  local alphPuzzleHost = runtime.alphPuzzleHost
  if alphPuzzleHost ~= nil then
    local scheduler = runtime.session and runtime.session.scriptScheduler or nil
    local blocked = type(alphPuzzleHost.blocksSave) == "function" and alphPuzzleHost:blocksSave(scheduler)
      or alphPuzzleHost:isActive()
    if blocked then
      return nil, "Save deferred: an alph picture puzzle is active"
    end
  end
  -- The registered Unown Report owns the field the same way while
  -- it blocks: no save may capture mid-book, nor during the owning
  -- script's tail before its foreground releases.
  local unownReportHost = runtime.unownReportHost
  if unownReportHost ~= nil then
    local scheduler = runtime.session and runtime.session.scriptScheduler or nil
    local blocked = type(unownReportHost.blocksSave) == "function" and unownReportHost:blocksSave(scheduler)
      or unownReportHost:isActive()
    if blocked then
      return nil, "Save deferred: an unown report is active"
    end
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
  local contestReason = contestBusyReason(runtime)
  if contestReason ~= nil then
    return nil, contestReason
  end
  local safariReason = safariBusyReason(runtime)
  if safariReason ~= nil then
    return nil, safariReason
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
  -- A running lighthouse light-up owns its beam model and screen fades:
  -- capture while it runs would describe a field mid-cinematic.
  local lighthouse = runtime.lighthouseLightUp
  if lighthouse ~= nil and not lighthouse:isStableForSave() then
    return nil, "Save deferred: a lighthouse light-up is active"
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
    safari = assert(runtime.safariZone, "field runtime has no solo Safari zone state"):capture(),
    pokeathlon = assert(runtime.pokeathlonSave, "field runtime has no Pokeathlon achievements"):capture(),
    fieldPoison = FieldPoisonSave.capture(assert(runtime.fieldPoison, "field runtime has no poison counter")),
    fieldFriendship = FieldFriendshipSave.capture(
      assert(runtime.fieldFriendship, "field runtime has no friendship counter")
    ),
    daycare = assert(runtime.daycare, "field runtime has no Day Care state"):capture(),
    battlePoints = assert(runtime.battlePoints, "field runtime has no Battle Point wallet"):capture(),
    encounters = EncounterSave.capture(assert(runtime.roamerState, "field runtime has no roamer state")),
    pokedex = assert(runtime.dexKnowledge, "field runtime has no dex knowledge"):bucket(),
    battleFrontier = assert(runtime.battleFrontierRecords, "field runtime has no Battle Frontier records"):bucket(),
    gameStats = assert(runtime.gameStats, "field runtime has no game stats"):bucket(),
    berryPots = assert(runtime.berryPots, "field runtime has no berry pots"):capture(),
    easyChat = assert(runtime.easyChatState, "field runtime has no word state"):capture(),
    gymmick = assert(runtime.gymMechanism, "field runtime has no gym mechanism"):capture(),
    followingMon = assert(runtime.followingMonState, "field runtime has no follower inhibit state"):capture(),
    pokewalker = assert(runtime.pokewalkerState, "field runtime has no walker state"):capture(),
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
  -- The capture runs while the avatar is still settled: the saving pose
  -- below would trip the avatar-stability gate (touch_save_app.c sets its
  -- pose before Field_SaveGameNormal, whose visual never enters the record).
  local record, reason = runtime:_captureManualSaveFromMenu()
  assert(record, reason)
  -- The retail pose is conditional: walking shows saving, Rocket shows
  -- rocket_saving, any other durable (cycling, surfing) shows no pose
  -- (Field_PlayerMovementSavingSet returns NULL outside those states).
  local avatar = runtime.playerAvatar
  local poseName, durableName
  if avatar ~= nil and type(avatar.durableState) == "function" then
    local durable = avatar:durableState()
    if durable == "walking" then
      poseName, durableName = "saving", "walking"
    elseif durable == "rocket" then
      poseName, durableName = "rocket_saving", "rocket"
    end
  end
  if poseName ~= nil then
    local ownedAvatar = assert(avatar, "manual Save poses through the avatar transition owner")
    ownedAvatar:queueTransition(poseName)
    assert(type(runtime.applyAvatarTransitions) == "function", "manual Save materializes the pose through the runtime")
    runtime:applyAvatarTransitions()
  end
  local function publish()
    if runtime.savePublished then
      runtime.saveStore:save(record)
    else
      runtime.saveStore:publishFirst(record)
      runtime.savePublished = true
    end
  end
  local publishOk, publishErr = pcall(publish)
  if not publishOk then
    -- A failed write never shows Game Saved nor plays the jingle
    -- (touch_save_app.c SAVE_FAILED): restore the pose before surfacing.
    if poseName ~= nil then
      local ownedAvatar = assert(avatar, "manual Save restores through the avatar transition owner")
      ownedAvatar:queueTransition(assert(durableName, "manual Save restores its durable pose"))
      runtime:applyAvatarTransitions()
    end
    error(publishErr, 0)
  end
  -- PRINT_SAVED_MESSAGE (msg 0040:16, player name via TRNAME): the modal
  -- holds the field while the printer runs, exactly like the poison-cure
  -- chain. The pose stays held across the message so the synchronous
  -- publish -- which takes no frames -- remains perceptible; retail clears
  -- before its message only because its NAND write already held the pose.
  local dialogueHost =
    assert(runtime.scripts and runtime.scripts.dialogueHost, "manual Save requires the dialogue host")
  local sessionDialogue =
    assert(runtime.session and runtime.session.dialogue, "manual Save requires the field dialogue")
  local formatted = dialogueHost:resolveMessage("msg.hgss.0040.00016", {}, { [0] = { text = "player_name" } })
  local frameIndex = runtime.playerData and runtime.playerData.options and runtime.playerData.options.textFrame or nil
  local handle
  local openOk, openErr = pcall(function()
    handle = sessionDialogue:open({
      id = "field-manual-save",
      message = formatted,
      allowCancel = false,
      frameIndex = frameIndex,
    })
  end)
  if not openOk then
    if poseName ~= nil then
      local ownedAvatar = assert(avatar, "manual Save restores through the avatar transition owner")
      ownedAvatar:queueTransition(assert(durableName, "manual Save restores its durable pose"))
      runtime:applyAvatarTransitions()
    end
    error(openErr, 0)
  end
  -- The jingle fires after the print with a retail-style hold before the
  -- auto-close (touch_save_app.c SAVE_SUCCEEDED + CloseApp >30 frames;
  -- game_clear.c WAIT_SE_SAVE_FRAMES covers the ending's own save). The
  -- hold covers the jingle's full audible length so the saving pose stays
  -- held until the jingle ends. The per-tick stepper below owns the
  -- SE-once/hold/auto-close/pose-restore; these callbacks only cover an
  -- externally cancelled box.
  local function restore()
    if poseName ~= nil then
      local ownedAvatar = assert(avatar, "manual Save restores through the avatar transition owner")
      ownedAvatar:queueTransition(assert(durableName, "manual Save restores its durable pose"))
      runtime:applyAvatarTransitions()
    end
    runtime.saveFeedback = nil
  end
  assert(handle, "manual Save dialogue open returns a handle")
  handle:onComplete(restore)
  handle:onCancel(restore)
  handle:onError(restore)
  runtime.saveFeedback = { pose = poseName, durable = durableName, sePlayed = false, hold = 0 }
end

return FieldSaveCoordinator
