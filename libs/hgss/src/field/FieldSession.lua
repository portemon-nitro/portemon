-- Runs the authoritative field simulation on the fixed source tick; the host
-- owns the render-delta accumulator and drives `updateFixed` once per tick.
-- Player movement advances before the camera so both consume the same
-- continuous XYZ. A modal dialogue owns the tick: once the fade/transition
-- phase (which cannot be active while a dialogue is open) has advanced, the
-- session steps the dialogue, advances the scene animation clock, and
-- returns, so movement, warps, interactions, actor pose clocks, and the
-- camera freeze until the dialogue closes.
-- Each fixed tick without an explicit snapshot samples fresh input, so an
-- edge can never be replayed across catch-up ticks.
--
-- Step 6 is wired through the `interactions`
-- service: `resolve(snapshot)` returns an immutable InteractionIntent for an
-- idle player's Action edge, which the session dispatches to
-- `scriptClient:consume(intent, tick)`. A consumed interaction owns the
-- tick, so the same edge can never also start a move or a warp. There is no
-- fallback client: the load-time binding audit guarantees bindings for every
-- runtime map represented by the generated binding manifest.
-- The resolve service is invoked with the interactions table as self (colon
-- style), so implementations must declare a leading self parameter.
--
-- The session owns field-policy audio updates at semantic boundaries and
-- semantic effects from field traversal. FieldRuntime composes global sound
-- frame work after each fixed field tick.

local SourceTick = require("libs.hgss.src.field.SourceTick")
local FieldNavigation = require("libs.hgss.src.field.FieldNavigation")
local TransitionTrigger = require("libs.hgss.src.transition.TransitionTrigger")
local WarpSystem = require("libs.hgss.src.transition.WarpSystem")
local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
local FieldMapEntryController = require("libs.hgss.src.field.FieldMapEntryController")
local Errors = require("libs.errors.src.Errors")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local IceBlocks = require("libs.hgss.src.field.IceBlocks")
local FieldStepSounds = require("libs.hgss.src.world.FieldStepSounds")

---@class FieldSessionOptions
---@field versionId string
---@field currentMap RuntimeFieldMap
---@field player FieldPlayer
---@field camera FieldCamera
---@field transition FieldTransition
---@field actors FieldActorManager
---@field playerVisual FieldPlayerVisual?
---@field dialogue FieldDialogueController
---@field input FieldInput
---@field interactions FieldSession.Interactions
---@field eventResolver table<string, unknown>
---@field eventState FieldEventState
---@field scriptScheduler Scheduler
---@field scriptClient ScriptInteractionClient
---@field menuHost FieldMenuHost
---@field contextChoice ContextChoiceProvider
---@field yesNoHost FieldYesNoHost? the live choice presentation host; while modal the tick's UI events route to the script scheduler
---@field contextChoicePresentation (fun(): { active: boolean, selectedIndex: integer, yesText: string, noText: string, frameIndex: integer? }|nil)? contextual presentation record shared by draw and pointer translation; required with a choice host
---@field starterChoice table<string, unknown>? the modal starter-choice surface; while active the tick's UI events route to the script scheduler
---@field partySelection table<string, unknown>? the modal script-party surface; while active the tick's UI events route to the script scheduler
---@field martHost table<string, unknown>? the modal script-mart surface; while active the tick's UI events route to the script scheduler
---@field bankHost table<string, unknown>? the modal Mom bank amount screen; while active the tick's pointer events route to the script scheduler
---@field kurtBoxHost table<string, unknown>? the modal Kurt selector; while active UI events route to its blocking task
---@field registeredItemUse (fun(slot: integer): boolean)? uses the key item registered to a slot (true when the use claimed the field)
---@field monNaming table<string, unknown>? the script-owned mon Naming Screen surface
---@field signpost FieldSignpostController
---@field applicationHost FieldApplicationHost the one application modal owner (Start Menu and its destinations)
---@field pcApplications table<string, unknown> script-owned PC child host
---@field pokegearApplications FieldSession.PokegearHost? script-owned companion host; absent sessions route no companion lane
---@field easyChatScriptHost FieldSession.EasyChatHost? script-owned word editor host; absent sessions route no editor lane
---@field safariAreaCustomizerScriptHost FieldSession.EasyChatHost? script-owned area customizer host; absent sessions route no customizer lane
---@field safariDecorationScriptHost FieldSession.EasyChatHost? script-owned decoration host; absent sessions route no decoration lane
---@field alphInscriptionHost FieldSession.EasyChatHost? script-owned inscription host; absent sessions route no inscription lane
---@field photoCaptureHost FieldSession.EasyChatHost? script-owned capture host; absent sessions route no capture lane
---@field alphPuzzleHost FieldSession.EasyChatHost? script-owned picture-puzzle host; absent sessions route no puzzle lane
---@field unownReportHost FieldSession.EasyChatHost? script-owned Unown Report host; absent sessions route no report lane
---@field safariInteractionFacts (fun(): { placeEligible: boolean, removeEligible: boolean }?)? safari admission facts for interaction snapshots
---@field voltorbFlipScriptHost FieldSession.VoltorbFlipHost? script-owned card game host; absent sessions route no card game lane
---@field pokemonCare table<string, unknown>? script-owned care child host; while active the tick's input routes to the script scheduler
---@field fieldEntranceIndicator FieldEntranceIndicator
---@field terrainEffects FieldTerrainEffectController?
---@field playerAvatar FieldPlayerAvatarState? surf-phase owner stepped once per fixed tick
---@field progression PlayerProgression? Running Shoes owner and badge reads; absent sessions never run or Surf
---@field partyKnowsMove (fun(move: string): boolean)? whether a party mon knows the mon catalog's move key (Surf's is SURF); absent sessions never resolve Surf
---@field audio { updateField: fun(self: table<string, unknown>), play: fun(self: table<string, unknown>, idOrSymbol: string), playFootstep: fun(self: table<string, unknown>, sequence: string, fieldBank: boolean), stopSequenceWithFade: (fun(self: table<string, unknown>, idOrSymbol: string, durationFrames: integer))? }?
---@field navigationBoundary table<string, unknown>?
---@field fieldMoves FieldSession.FieldMoves? validated push/disembark port; absent sessions bump boulders
---@field gymMechanism FieldSession.GymMechanism? completed-step claim of the active gym mechanism; absent sessions claim no mechanism step
---@field roamerTransitions FieldSession.RoamerTransitions? connection-form roamer transition publication; absent sessions move no roamer
---@field overworld table<string, unknown>? lifecycle owner; absent sessions keep script scheduling but suspend ordinary field work
---@field initController table<string, unknown>|nil
---@field enterMapActors fun()?
---@field autoAcknowledgePresentation boolean?
---@field incomingCalls FieldSession.IncomingCalls? ambient incoming-call collaborator; absent sessions offer no phone opportunity
---@field trainerSightClaim (fun(): boolean)? session-owned ordinary-input sight admission; the concrete composition supplies the retail coordinator

---@class FieldSession.RoamerTransitions
---@field connection fun(sourceMapId: integer, destinationMapId: integer) the source connection-entry roamer transition

---@class FieldSession.Interactions
---@field resolve fun(self: FieldSession.Interactions, snapshot: InteractionResolverSnapshot): InteractionIntent?

---@class FieldSession.FieldMoves
---@field tryStrengthPush fun(self: FieldSession.FieldMoves, snapshot: table<string, unknown>): table<string, unknown>
---@field discardPending fun(self: FieldSession.FieldMoves)
---@field requestDisembark fun(self: FieldSession.FieldMoves): table<string, unknown>
---@field clearTransient fun(self: FieldSession.FieldMoves)
---@field requestWaterfallDescent fun(self: FieldSession.FieldMoves): table<string, unknown>

-- The active gym mechanism's completed-step claim: the one place a committed
-- step asks before ordinary step and warp work runs. Its Fuchsia bump cue
-- answers which sound a blocked step plays while that kind is installed.
---@class FieldSession.GymMechanism
---@field tryClaimCompletedStep fun(self: FieldSession.GymMechanism, step: table<string, unknown>): boolean
---@field fuchsiaBumpCue fun(self: FieldSession.GymMechanism, fieldX: integer, fieldZ: integer): { handled: boolean, sequence: string? }
---@field noteViridianSlide fun(self: FieldSession.GymMechanism, behavior: integer)

---@class FieldSession.IncomingCalls
---@field onOpportunity fun(self: FieldSession.IncomingCalls, args: table<string, unknown>)
---@field notification fun(self: FieldSession.IncomingCalls): false|table<string, unknown>
---@field accept fun(self: FieldSession.IncomingCalls, parentOwner: string): table<string, unknown>

---@class FieldSession.PokegearHost
---@field isActive fun(self: FieldSession.PokegearHost): boolean
---@field activeHandle fun(self: FieldSession.PokegearHost): table<string, unknown>?
---@field step fun(self: FieldSession.PokegearHost, handle: table<string, unknown>, events: table[])
---@field result fun(self: FieldSession.PokegearHost, handle: table<string, unknown>): table<string, unknown>?
---@field close fun(self: FieldSession.PokegearHost, handle: table<string, unknown>)
---@field cancel fun(self: FieldSession.PokegearHost, reason: string)

---@class FieldSession.EasyChatHost
---@field isActive fun(self: FieldSession.EasyChatHost): boolean
---@field activeHandle fun(self: FieldSession.EasyChatHost): table<string, unknown>?
---@field activeUiInput fun(self: FieldSession.EasyChatHost): unknown
---@field cancelPointerCapture fun(self: FieldSession.EasyChatHost)

---@class FieldSession.VoltorbFlipHost
---@field isActive fun(self: FieldSession.VoltorbFlipHost): boolean
---@field activeHandle fun(self: FieldSession.VoltorbFlipHost): table<string, unknown>?
---@field activeUiInput fun(self: FieldSession.VoltorbFlipHost): unknown
---@field cancelPointerCapture fun(self: FieldSession.VoltorbFlipHost)

---@class FieldSession
---@field _modalBefore table<string, boolean> reused modal-status record of the tick start edge
---@field _modalAfter table<string, boolean> reused modal-status record of the tick end edge
---@field private _stepSounds FieldStepSounds the player's footstep toggle and terrain-sound policy
---@field versionId string
---@field currentMap RuntimeFieldMap
---@field player FieldPlayer
---@field camera FieldCamera
---@field transition FieldTransition
---@field actors FieldActorManager
---@field playerVisual FieldPlayerVisual?
---@field dialogue FieldDialogueController
---@field input FieldInput
---@field interactions FieldSession.Interactions
---@field eventResolver table<string, unknown>
---@field eventState FieldEventState
---@field scriptScheduler Scheduler
---@field scriptClient ScriptInteractionClient
---@field menuHost FieldMenuHost
---@field contextChoice ContextChoiceProvider
---@field yesNoHost FieldYesNoHost? the live choice presentation host; while modal the tick's UI events route to the script scheduler
---@field contextChoicePresentation (fun(): { active: boolean, selectedIndex: integer, yesText: string, noText: string, frameIndex: integer? }|nil)? contextual presentation record shared by draw and pointer translation; required with a choice host
---@field starterChoice table<string, unknown>? the modal starter-choice surface; while active the tick's UI events route to the script scheduler
---@field partySelection table<string, unknown>? the modal script-party surface; while active the tick's UI events route to the script scheduler
---@field martHost table<string, unknown>? the modal script-mart surface; while active the tick's UI events route to the script scheduler
---@field bankHost table<string, unknown>? the modal Mom bank amount screen; while active the tick's pointer events route to the script scheduler
---@field kurtBoxHost table<string, unknown>? the modal Kurt selector; while active UI events route to its blocking task
---@field registeredItemUse (fun(slot: integer): boolean)? uses the key item registered to a slot (true when the use claimed the field)
---@field monNaming table<string, unknown>? the script-owned mon Naming Screen surface
---@field signpost FieldSignpostController the fixed-tick signpost controller (save-gate interrogation only; the scheduler steps it)
---@field applicationHost FieldApplicationHost the one application modal owner (Start Menu and its destinations)
---@field pcApplications table<string, unknown> script-owned PC child host
---@field pokegearApplications FieldSession.PokegearHost? script-owned companion host behind calls and town-map opens
---@field easyChatScriptHost FieldSession.EasyChatHost? script-owned word editor host behind editor commands
---@field safariAreaCustomizerScriptHost FieldSession.EasyChatHost? script-owned area customizer host behind editor commands
---@field safariDecorationScriptHost FieldSession.EasyChatHost? script-owned decoration host behind arrangement commands
---@field alphInscriptionHost FieldSession.EasyChatHost? script-owned inscription host behind inscription commands
---@field photoCaptureHost FieldSession.EasyChatHost? script-owned capture host behind the photographer command
---@field alphPuzzleHost FieldSession.EasyChatHost? script-owned picture-puzzle host behind puzzle commands
---@field unownReportHost FieldSession.EasyChatHost? script-owned Unown Report host behind the registered report command
---@field safariInteractionFacts (fun(): { placeEligible: boolean, removeEligible: boolean }?)? safari admission facts for interaction snapshots
---@field voltorbFlipScriptHost FieldSession.VoltorbFlipHost? script-owned card game host behind the casino command
---@field pokemonCareApplications table<string, unknown>? script-owned care child host behind hatch/trade/reminder/Summary opens
---@field fieldEntranceIndicator FieldEntranceIndicator
---@field terrainEffects FieldTerrainEffectController?
---@field playerAvatar FieldPlayerAvatarState? surf-phase owner stepped once per fixed tick
---@field progression PlayerProgression? Running Shoes owner and badge reads; absent sessions never run or Surf
---@field partyKnowsMove (fun(move: string): boolean)? whether a party mon knows the mon catalog's move key (Surf's is SURF); absent sessions never resolve Surf
---@field audio { updateField: fun(self: table<string, unknown>), play: fun(self: table<string, unknown>, idOrSymbol: string), playFootstep: fun(self: table<string, unknown>, sequence: string, fieldBank: boolean), stopSequenceWithFade: (fun(self: table<string, unknown>, idOrSymbol: string, durationFrames: integer))? }?
---@field initController table<string, unknown>|nil
---@field mapEntryStage FieldMapEntryStage? read-only view of mapEntryController state
---@field mapEntryMode FieldMapEntryMode? read-only mode of the most recent map entry, kept after it completes
---@field mapEntryController FieldMapEntryController
---@field private fieldMoves FieldSession.FieldMoves? validated push/disembark port; absent sessions bump boulders
---@field private _navigation FieldNavigation? ephemeral tap-navigation controller; absent sessions admit no route
---@field gymMechanism FieldSession.GymMechanism? completed-step claim of the active gym mechanism; absent sessions claim no mechanism step
---@field private overworld table<string, unknown>|nil
---@field roamerTransitions FieldSession.RoamerTransitions? connection-form roamer transition publication; absent sessions move no roamer
---@field incomingCalls FieldSession.IncomingCalls? ambient incoming-call collaborator; absent sessions offer no phone opportunity
---@field private fieldCallHandle table<string, unknown>? private foreground call handle this field session steps and releases
---@field childResumePending boolean
---@field _battleReturnInitStage "load"|"resume"|nil lifecycle a battle return is still settling, when present
---@field battleActive boolean whether an application battle owns player input
---@field foregroundHold boolean whether a presented battle holds field gameplay advancement
---@field _committedStepSerial integer monotonic identity behind unclaimed completed steps
---@field _committedStep table<string, unknown>? latest unclaimed completed step, consumed once
---@field tick integer
---@field accumulator number
---@field navigationBoundary table<string, unknown>?
---@field _boundaryMovementDirection FieldDirection?
---@field _actorLocked fun(actorId: string): boolean
---@field _tickScratch FieldSession.TickScratch
---@field _trainerSightClaim (fun(): boolean)? session-owned ordinary-input sight admission
---@field _pendingMenuRequest { feedbackSource: string? }? buffered closed-HUD menu edge
---@field _menuAcknowledgementOutcome { source: string, accepted: boolean }? resolved pointer feedback
local FieldSession = {}

---@param self FieldSession
---@param key string
---@return unknown
local function fieldSessionIndex(self, key)
  if key == "mapEntryStage" then
    return self.mapEntryController:currentStage()
  end
  if key == "mapEntryMode" then
    return self.mapEntryController:lastEntryMode()
  end
  return FieldSession[key]
end

FieldSession.__index = fieldSessionIndex

-- The field simulation advances on the HGSS source tick.
FieldSession.FIXED_HZ = SourceTick.HZ
FieldSession.FIXED_DT = SourceTick.DT
FieldSession.MAX_CATCH_UP_TICKS = 5

-- The first native flypoint flag; flypoint indices count from it.
local FIRST_FLYPOINT_FLAG = assert(FieldScriptSymbols.flagsByName.FLAG_SYS_FLYPOINT_PALLET)
local ENGAGING_STATIC_POKEMON_FLAG = assert(FieldScriptSymbols.flagsByName.FLAG_ENGAGING_STATIC_POKEMON)

local DIRECTION_DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}

-- Name the live strength boulder directly ahead of the player, if any.
-- Ordinary NPCs, walls, and empty tiles yield nothing: only an enabled
-- boulder claims the movement attempt, so collision, ledges, and
-- coordinate arbitration below never see a substituted tile.
---@param self FieldSession
---@param direction string
---@return string? boulder actor id
local function facingBoulder(self, direction)
  local offset = DIRECTION_DELTAS[direction]
  if offset == nil or self.player.surfaceId == nil then
    return nil
  end
  local actor = self.actors:getAt(self.currentMap.mapId, {
    fieldX = self.player.fieldX + offset.x,
    fieldZ = self.player.fieldZ + offset.z,
    surfaceId = self.player.surfaceId,
  })
  if actor == nil then
    return nil
  end
  local event = actor.sourceEvent
  if event == nil or event.obstacleKind ~= "strength_boulder" then
    return nil
  end
  return actor.actorId
end

---@class FieldSession.TickScratch
---@field schedulerInput table<string, unknown>
---@field terrainInput { fieldX: integer, fieldZ: integer, facing: string }
---@field cameraTarget { x: number, y: number, z: number }
---@field entranceInput { map: RuntimeFieldMap, player: FieldPlayer, transition: { ownsField: boolean } }
---@field coordinateProbe { fieldX: integer, fieldZ: integer, facing: string }
---@field terrainResponseInput table<string, unknown>
---@field terrainOwners table<string, { fieldX: integer, fieldZ: integer, facing: string }>
---@field terrainOwnerRecords table<string, { fieldX: integer, fieldZ: integer, facing: string }>
---@field playerPresentation { locomotionActive: boolean, gesturePose: string?, gestureTick: integer?, gestureOffsetY: number, ordinaryStepSpeed: ("normal"|"run")?, scriptedPoseDelta: integer?, ordinaryPoseDelta: integer?, animationFrozen: boolean }
---@field carriedMovementInput table<string, unknown>
---@field heldMovementInput table<string, unknown>
---@field interactionSnapshot table<string, unknown>
---@field actorContext table<string, unknown>
---@field playerFacts { fieldX: integer, fieldZ: integer, surfaceId: integer, worldY: number }
---@field collisionCandidates table[]

-- Fixed-tick orchestration inputs owned by the session for its lifetime.
-- Each record has exactly one consuming collaborator shape; every use
-- overwrites all required fields and clears optional ones before the call,
-- because every consumer reads its input synchronously and never retains it.
-- The collision slots are preallocated so warmed ticks reuse them.
---@param actorLocked fun(actorId: string): boolean
---@return FieldSession.TickScratch
local function newTickScratch(actorLocked)
  local collisionCandidates = {
    { fieldX = 0, fieldZ = 0, surfaceId = 0 },
    { fieldX = 0, fieldZ = 0, surfaceId = 0 },
  }
  local playerFacts = { fieldX = 0, fieldZ = 0, surfaceId = 0, worldY = 0 }
  return {
    schedulerInput = {},
    terrainInput = { fieldX = 0, fieldZ = 0, facing = "south" },
    cameraTarget = { x = 0, y = 0, z = 0 },
    entranceInput = { map = nil, player = nil, transition = { ownsField = false } },
    coordinateProbe = { fieldX = 0, fieldZ = 0, facing = "south" },
    terrainOwners = {},
    terrainOwnerRecords = {},
    terrainResponseInput = {
      committed = true,
      destination = {
        behavior = 0,
        fieldX = 0,
        fieldZ = 0,
        worldY = 0,
        originY = 0,
      },
      direction = "south",
    },
    playerPresentation = {
      locomotionActive = false,
      gesturePose = nil,
      gestureTick = nil,
      gestureOffsetY = 0,
      ordinaryStepSpeed = nil,
      scriptedPoseDelta = nil,
      ordinaryPoseDelta = nil,
    },
    carriedMovementInput = {},
    heldMovementInput = {},
    interactionSnapshot = {},
    actorContext = {
      autonomousLocked = false,
      actorLocked = actorLocked,
      player = playerFacts,
      playerCandidates = collisionCandidates,
    },
    playerFacts = playerFacts,
    collisionCandidates = collisionCandidates,
  }
end

local function collapseCameraInterpolation(camera)
  if camera.collapseRenderInterpolation then
    camera:collapseRenderInterpolation()
  end
end

-- Settles the committed visual pair without moving any logical anchor: the
-- gait visual rests, the player render pair collapses onto its committed
-- tile, and the camera pair collapses onto its committed view. Sampling the
-- fresh camera target stays with the arrival path below; the hold edge must
-- not resample, so a freeze never records new camera history.
---@param self FieldSession
local function settleHeldPairs(self)
  if self.playerVisual then
    self.playerVisual:settle()
  end
  if type(self.player.collapseRenderInterpolation) == "function" then
    self.player:collapseRenderInterpolation()
  end
  collapseCameraInterpolation(self.camera)
end

---@param scheduler table<string, unknown>
---@return string?
local function foregroundEnvironmentId(scheduler)
  if scheduler.foregroundEnvironmentId then
    return scheduler:foregroundEnvironmentId()
  end
  return nil
end

---@param scheduler table<string, unknown>
---@return boolean
local function playerInputOwned(scheduler)
  if scheduler.playerInputOwned then
    return scheduler:playerInputOwned()
  end
  return scheduler:playerMovementLocked()
end

---@param options unknown
---@return FieldSession
-- Every collaborator the session steps on a tick is required here: the
-- production runtime supplies them unconditionally, so a session missing any
-- of them -- or missing an operation a tick path calls unconditionally -- is
-- a composition fault rather than a partial-tick configuration.
function FieldSession.new(options)
  assert(type(options) == "table", "field session options required")
  ---@cast options FieldSessionOptions
  assert(options and options.versionId and options.currentMap, "field session identity required")
  assert(
    options.currentMap and type(options.currentMap.updateAnimated) == "function",
    "field session current map animation clock required"
  )
  assert(
    options.player
      and options.player.updateFixed
      and options.player.advanceTickMotion
      and options.player.presentationState
      and options.player.presentationStateInto
      and options.player.collisionCandidatesInto
      and options.camera
      and options.camera.updateFixed,
    "field session player and camera required"
  )
  assert(
    options.transition and options.transition.updateFixed and options.transition.start,
    "field session transition required"
  )
  assert(options.actors and options.actors.step, "field session actors required")
  assert(options.input and options.input.snapshot, "field session input required")
  assert(options.dialogue and options.dialogue.isModal, "field session dialogue required")
  local scriptScheduler = options.scriptScheduler --[[@as table]]
  assert(
    scriptScheduler
      and scriptScheduler.step
      and scriptScheduler.foregroundTrigger
      and (scriptScheduler.playerInputOwned or scriptScheduler.playerMovementLocked),
    "field session script scheduler required"
  )
  assert(options.scriptClient and options.scriptClient.consume, "field session script client required")
  assert(options.menuHost and options.menuHost.isModal and options.menuHost.advance, "field session menu host required")
  assert(options.contextChoice and options.contextChoice.isActive, "field session context choice required")
  if options.yesNoHost ~= nil then
    assert(
      type(options.yesNoHost.isModal) == "function"
        and type(options.yesNoHost.inputEvents) == "function"
        and type(options.yesNoHost.inputEventsFor) == "function"
        and type(options.yesNoHost.clearBorrowedChoice) == "function",
      "field session choice host is invalid"
    )
    assert(
      type(options.contextChoicePresentation) == "function",
      "field session contextChoicePresentation callback required"
    )
  end
  assert(options.signpost and options.signpost.isModal, "field session signpost controller required")
  assert(
    options.applicationHost
      and options.applicationHost.isActive
      and options.applicationHost.updateFixed
      and options.applicationHost.requestOpen
      and options.applicationHost.takeReopen,
    "field session application host required"
  )
  assert(
    options.pcApplications and options.pcApplications.isActive and options.pcApplications.cancelPointerCapture,
    "field session PC application host required"
  )
  assert(options.interactions and options.interactions.resolve, "field session interaction resolver required")
  assert(
    options.fieldEntranceIndicator and options.fieldEntranceIndicator.updateFixed,
    "field entrance indicator required"
  )
  assert(
    options.eventResolver and options.eventResolver.resolveCoordinate and options.eventResolver.resolvePassiveSign,
    "field event resolver required"
  )
  assert(options.eventState and options.eventState.getVar and options.eventState.setFlag, "field event state required")
  if options.gymMechanism ~= nil then
    assert(
      type(options.gymMechanism.tryClaimCompletedStep) == "function",
      "field session gym mechanism port requires its completed-step claim"
    )
    assert(
      type(options.gymMechanism.fuchsiaBumpCue) == "function",
      "field session gym mechanism port requires its fuchsia bump cue"
    )
    assert(
      type(options.gymMechanism.noteViridianSlide) == "function",
      "field session gym mechanism port requires its viridian slide note"
    )
  end
  if options.roamerTransitions ~= nil then
    assert(
      type(options.roamerTransitions.connection) == "function",
      "field session roamer transitions fault a port requires its connection publication"
    )
  end
  if options.fieldMoves ~= nil then
    assert(
      type(options.fieldMoves.tryStrengthPush) == "function" and type(options.fieldMoves.discardPending) == "function",
      "field session push port requires tryStrengthPush and discardPending"
    )
    assert(
      type(options.fieldMoves.requestDisembark) == "function",
      "field session disembark port requires requestDisembark"
    )
    assert(
      type(options.fieldMoves.requestWaterfallDescent) == "function",
      "field session waterfall descent requires requestWaterfallDescent"
    )
    assert(
      type(options.fieldMoves.clearTransient) == "function",
      "field session map-lifetime reset requires clearTransient"
    )
  end
  if options.audio then
    assert(
      type(options.audio.updateField) == "function" and type(options.audio.play) == "function",
      "field session audio field-policy update and effect playback required"
    )
  end
  if options.incomingCalls ~= nil then
    assert(
      type(options.incomingCalls) == "table"
        and type(options.incomingCalls.onOpportunity) == "function"
        and type(options.incomingCalls.notification) == "function"
        and type(options.incomingCalls.accept) == "function",
      "field session incoming-call collaborator needs its opportunity, notification, and acceptance operations"
    )
  end
  if options.pokegearApplications ~= nil then
    assert(
      type(options.pokegearApplications) == "table"
        and type(options.pokegearApplications.isActive) == "function"
        and type(options.pokegearApplications.activeHandle) == "function"
        and type(options.pokegearApplications.step) == "function"
        and type(options.pokegearApplications.result) == "function"
        and type(options.pokegearApplications.close) == "function"
        and type(options.pokegearApplications.cancel) == "function",
      "field session companion host needs its active and handle operations"
    )
  end
  if options.easyChatScriptHost ~= nil then
    assert(
      type(options.easyChatScriptHost) == "table"
        and type(options.easyChatScriptHost.isActive) == "function"
        and type(options.easyChatScriptHost.activeHandle) == "function"
        and type(options.easyChatScriptHost.activeUiInput) == "function"
        and type(options.easyChatScriptHost.cancelPointerCapture) == "function",
      "field session word editor host needs its active and input operations"
    )
  end
  if options.safariAreaCustomizerScriptHost ~= nil then
    assert(
      type(options.safariAreaCustomizerScriptHost) == "table"
        and type(options.safariAreaCustomizerScriptHost.isActive) == "function"
        and type(options.safariAreaCustomizerScriptHost.activeHandle) == "function"
        and type(options.safariAreaCustomizerScriptHost.activeUiInput) == "function"
        and type(options.safariAreaCustomizerScriptHost.cancelPointerCapture) == "function",
      "field session area customizer host needs its active and input operations"
    )
  end
  if options.safariDecorationScriptHost ~= nil then
    assert(
      type(options.safariDecorationScriptHost) == "table"
        and type(options.safariDecorationScriptHost.isActive) == "function"
        and type(options.safariDecorationScriptHost.activeHandle) == "function"
        and type(options.safariDecorationScriptHost.activeUiInput) == "function"
        and type(options.safariDecorationScriptHost.cancelPointerCapture) == "function",
      "field session decoration host needs its active and input operations"
    )
  end
  if options.alphInscriptionHost ~= nil then
    assert(
      type(options.alphInscriptionHost) == "table"
        and type(options.alphInscriptionHost.isActive) == "function"
        and type(options.alphInscriptionHost.activeHandle) == "function"
        and type(options.alphInscriptionHost.activeUiInput) == "function"
        and type(options.alphInscriptionHost.cancelPointerCapture) == "function",
      "field session inscription host needs its active and input operations"
    )
  end
  if options.photoCaptureHost ~= nil then
    assert(
      type(options.photoCaptureHost) == "table"
        and type(options.photoCaptureHost.isActive) == "function"
        and type(options.photoCaptureHost.activeHandle) == "function"
        and type(options.photoCaptureHost.activeUiInput) == "function"
        and type(options.photoCaptureHost.cancelPointerCapture) == "function",
      "field session capture host needs its active and input operations"
    )
  end
  if options.alphPuzzleHost ~= nil then
    assert(
      type(options.alphPuzzleHost) == "table"
        and type(options.alphPuzzleHost.isActive) == "function"
        and type(options.alphPuzzleHost.activeHandle) == "function"
        and type(options.alphPuzzleHost.activeUiInput) == "function"
        and type(options.alphPuzzleHost.cancelPointerCapture) == "function",
      "field session picture-puzzle host needs its active and input operations"
    )
  end
  if options.unownReportHost ~= nil then
    assert(
      type(options.unownReportHost) == "table"
        and type(options.unownReportHost.isActive) == "function"
        and type(options.unownReportHost.activeHandle) == "function"
        and type(options.unownReportHost.activeUiInput) == "function"
        and type(options.unownReportHost.cancelPointerCapture) == "function",
      "field session Unown Report host needs its active and input operations"
    )
  end
  assert(
    options.safariInteractionFacts == nil or type(options.safariInteractionFacts) == "function",
    "field session safari interaction facts arrive as a callback"
  )
  if options.voltorbFlipScriptHost ~= nil then
    assert(
      type(options.voltorbFlipScriptHost) == "table"
        and type(options.voltorbFlipScriptHost.isActive) == "function"
        and type(options.voltorbFlipScriptHost.activeHandle) == "function"
        and type(options.voltorbFlipScriptHost.activeUiInput) == "function"
        and type(options.voltorbFlipScriptHost.cancelPointerCapture) == "function",
      "field session card game host needs its active and input operations"
    )
  end
  local session = setmetatable({
    _modalBefore = {},
    _modalAfter = {},
    versionId = options.versionId,
    currentMap = options.currentMap,
    player = options.player,
    camera = options.camera,
    transition = options.transition,
    actors = options.actors,
    playerVisual = options.playerVisual,
    dialogue = options.dialogue,
    input = options.input,
    interactions = options.interactions,
    eventResolver = options.eventResolver,
    eventState = options.eventState,
    scriptScheduler = options.scriptScheduler,
    scriptClient = options.scriptClient,
    menuHost = options.menuHost,
    contextChoice = options.contextChoice,
    yesNoHost = options.yesNoHost,
    contextChoicePresentation = options.contextChoicePresentation,
    starterChoice = options.starterChoice,
    partySelection = options.partySelection,
    martHost = options.martHost,
    bankHost = options.bankHost,
    kurtBoxHost = options.kurtBoxHost,
    registeredItemUse = options.registeredItemUse,
    monNaming = options.monNaming,
    signpost = options.signpost,
    applicationHost = options.applicationHost,
    pcApplications = options.pcApplications,
    fieldEntranceIndicator = options.fieldEntranceIndicator,
    terrainEffects = options.terrainEffects,
    playerAvatar = options.playerAvatar,
    progression = options.progression,
    partyKnowsMove = options.partyKnowsMove,
    audio = options.audio,
    initController = options.initController,
    mapEntryController = FieldMapEntryController.new({
      scriptScheduler = options.scriptScheduler,
      initController = options.initController,
      enterMapActors = options.enterMapActors,
      autoAcknowledgePresentation = options.autoAcknowledgePresentation == true,
    }),
    childResumePending = false,
    _battleReturnInitStage = nil,
    -- A map entry that lands the player on a terrain tile (tall grass)
    -- owes the standing tile's overlay: committed steps emit it, but the
    -- entry itself completes without one. The flag arms on every entry
    -- begin and clears on the first emission after the entry settles.
    _entryTerrainPending = false,
    battleActive = false,
    foregroundHold = false,
    _committedStepSerial = 0,
    _committedStep = nil,
    navigationBoundary = options.navigationBoundary,
    fieldMoves = options.fieldMoves,
    gymMechanism = options.gymMechanism,
    roamerTransitions = options.roamerTransitions,
    overworld = options.overworld,
    incomingCalls = options.incomingCalls,
    pokegearApplications = options.pokegearApplications,
    easyChatScriptHost = options.easyChatScriptHost,
    safariAreaCustomizerScriptHost = options.safariAreaCustomizerScriptHost,
    safariDecorationScriptHost = options.safariDecorationScriptHost,
    alphInscriptionHost = options.alphInscriptionHost,
    photoCaptureHost = options.photoCaptureHost,
    alphPuzzleHost = options.alphPuzzleHost,
    unownReportHost = options.unownReportHost,
    safariInteractionFacts = options.safariInteractionFacts,
    voltorbFlipScriptHost = options.voltorbFlipScriptHost,
    pokemonCareApplications = options.pokemonCare,
    fieldCallHandle = nil,
    tick = 0,
    accumulator = 0,
    _boundaryMovementDirection = nil,
    -- One buffered closed-HUD menu edge: a tap that lands mid-step waits
    -- for the first safe idle boundary instead of dying with its tick. No
    -- repeat action: the buffer holds at most one edge and dies on any
    -- ownership claim, manual movement, reset, focus loss, or disposal.
    _pendingMenuRequest = nil,
    _menuAcknowledgementOutcome = nil,
    -- One ephemeral tap-to-walk request: the controller owns its budgets
    -- and route cursor; the session only arbitrates its ordinary intents.
    -- Never survives a modal/transition owner, manual input, map entry,
    -- focus loss, or disposal.
    _navigation = FieldNavigation.new(),
    -- Set while an auto edge (or final turn/action) rides the ordinary
    -- tail: suppresses the held-direction carry so no auto step chains.
    _navigationDroveTick = false,
    _trainerSightClaim = options.trainerSightClaim,
    _stepSounds = FieldStepSounds.new(),
  }, FieldSession)
  -- One lock predicate for the session lifetime: it consults the scheduler
  -- at invocation time and never caches a lock result.
  local function actorLocked(actorId)
    return session.scriptScheduler:autonomousActorLocked(actorId)
  end
  session._actorLocked = actorLocked
  session._tickScratch = newTickScratch(session._actorLocked)
  return session
end

-- The single session-owned ordinary-input admission for ambient trainer
-- sight, supplied by the concrete composition. The claim runs immediately
-- after a refused on-frame script and before lower-priority step/input work,
-- matching the source FieldInput_Process order (on-frame table, then
-- TryGetSeenByNpcTrainers). Advancement of an already engaged approach
-- stays with the coordinator's own fixed update; only new-sight admission
-- rides this arbiter, so a simultaneously eligible on-frame script keeps the
-- tick and no second on-frame evaluation exists.
---@param claim (fun(): boolean)? returns true when sight consumed the tick
function FieldSession:setTrainerSightClaim(claim)
  assert(claim == nil or type(claim) == "function", "the trainer sight claim is a function or nil")
  self._trainerSightClaim = claim
end

-- Announces the map the entry is installing to the actor owner before the
-- on-transition lifecycle advances: the source loads the destination's
-- object-event table first (fieldmap.c::FieldSystem_InitMapOnEnter) and
-- creates its objects afterwards, so a transition script may write an object's
-- default movement or facing for the object the field creates later.
---@param self FieldSession
function FieldSession:_announceEntryMap()
  local actors = self.actors
  if actors ~= nil and actors.beginEntry ~= nil then
    actors:beginEntry(self.currentMap)
  end
end

-- Source FlypointFlagAction: entering a fly map marks its flypoint visited,
-- which the region map's visited art and the Fly destinations read.
---@param self FieldSession
function FieldSession:_markEntryFlypoint()
  local flypoint = self.currentMap.fieldData.entryFlypoint
  if flypoint ~= nil then
    self.eventState:setFlag(FIRST_FLYPOINT_FLAG + flypoint)
  end
end

-- Source FieldSystem_ResetStateOnWarp and _OnMapConnection clear the
-- Strength enablement and mark the entered fly map's flypoint whenever a map
-- is entered by warp or connection. A load (a restored game opening the field
-- on its saved map) is not a map-enter: it runs the map's load and resume
-- scripts without its transition scripts and marks no flypoint.
---@param mode FieldMapEntryMode? defaults to a warp entry
---@param options { scriptedWarp: boolean? }? map-entry lifecycle options
function FieldSession:beginMapEntry(mode, options)
  self:cancelPendingMenu()
  if self.fieldMoves ~= nil then
    self.fieldMoves:clearTransient()
  end
  if mode ~= "load" then
    self:_markEntryFlypoint()
    -- Retail FieldSystem_InitMapOnEnter also zeroes the map-temp flags
    -- and temp variables here, before the destination's transition
    -- scripts run and its actors are created: a flag a previous map set
    -- (for its own cut tree, say) must not hide this map's objects,
    -- which is how the Ilex Forest Cut tree vanished on a first visit.
    self.eventState:clearTempFieldEventData()
  end
  self:validateSurfSpawn()
  self:_announceEntryMap()
  self.mapEntryController:begin(mode or "full", options)
  self._entryTerrainPending = true
end

-- Cancels only the foreground call handle this session opened (an
-- answered ring or a forced source trigger). Scripted Pokegear tasks
-- remain owned by their scheduler and never enter this lane.
---@param self FieldSession
---@param reason string
function FieldSession:_cancelFieldCall(reason)
  local handle = self.fieldCallHandle
  if handle == nil then
    return
  end
  local host = assert(self.pokegearApplications, "an owned field call keeps its composed host")
  local activeHandle = host:activeHandle()
  if activeHandle == handle then
    host:cancel(reason)
  elseif activeHandle == nil then
    host:close(handle)
  end
  self.fieldCallHandle = nil
  self.input:clearUi()
end

-- Releases the session-owned call before FieldRuntime disposes the shared
-- phone host. The host's cancel operation releases the feature lease once.
function FieldSession:dispose()
  self:cancelPendingMenu()
  self:_cancelFieldCall("field-session-disposed")
end

-- A surfing avatar must stand on surfable water: an old save, warp, or
-- swap that beaches the avatar fails entry instead of floating it on
-- land. Every other durable state enters unconditionally.
function FieldSession:validateSurfSpawn()
  local avatar = self.playerAvatar
  if avatar == nil then
    return
  end
  if avatar:status().durableState ~= "surfing" then
    return
  end
  local player, map = self.player, self.currentMap
  local ok, behavior = pcall(function()
    local localX, localZ = FieldCoordinates.fieldToLocal(map, player.fieldX, player.fieldZ)
    return map.collision:getLocal(localX, localZ).behavior
  end)
  if not ok then
    Errors.raise(FieldErrors.PLAYER_AVATAR_INVALID, "surfing avatar entry requires a readable tile", {
      fieldX = player.fieldX,
      fieldZ = player.fieldZ,
    })
  end
  if not MetatileBehavior.isSurfableWater(behavior) then
    Errors.raise(FieldErrors.PLAYER_AVATAR_INVALID, "surfing avatar entry requires surfable water", {
      fieldX = player.fieldX,
      fieldZ = player.fieldZ,
    })
  end
end

function FieldSession:onChildApplicationResume()
  self.childResumePending = true
end

-- Retail battle return restores the field overlay before the suspended
-- script resumes (src/encounter.c Task_RestoreOverworld into
-- FieldMap_Init), so INIT_SCRIPT_ON_LOAD and then INIT_SCRIPT_ON_RESUME
-- run as the field reopens. Scripted static encounters depend on the
-- load ordering: they set FLAG_ENGAGING_STATIC_POKEMON before their
-- WildBattle and their on-load script turns it into the static's hide
-- flag and hides the actor; if the resumed script cleared the engaging
-- flag first, the hide would never happen. The load is therefore owed
-- only while that flag stands. The resume is owed whenever the map binds
-- one: maps whose on-resume swaps a battled trainer for its post-battle
-- stand-in (armed by a sentinel variable set before the TrainerBattle)
-- resume their script against that stand-in, so the continuation must
-- not run first. Polling starts each owed lifecycle exactly once, in
-- order. Returns true when settled (or nothing is owed).
---@return boolean settled
function FieldSession:advanceBattleReturnInit()
  local controller = self.initController
  if controller == nil then
    return true
  end
  local stage = self._battleReturnInitStage
  if stage ~= nil then
    if not controller:isLifecycleSettled() then
      return false
    end
    self._battleReturnInitStage = nil
    if stage == "resume" then
      return true
    end
    -- The load settled: only the resume may still be owed by this return.
    if controller:hasLifecycle("on_resume") then
      assert(controller:startLifecycle("on_resume", self.tick + 1))
      self._battleReturnInitStage = "resume"
      return false
    end
    return true
  end
  if controller:hasLifecycle("on_load") and self.eventState:isFlagSet(ENGAGING_STATIC_POKEMON_FLAG) then
    assert(controller:startLifecycle("on_load", self.tick + 1))
    self._battleReturnInitStage = "load"
    return false
  end
  if controller:hasLifecycle("on_resume") then
    assert(controller:startLifecycle("on_resume", self.tick + 1))
    self._battleReturnInitStage = "resume"
    return false
  end
  return true
end

-- Drops one buffered closed-HUD menu edge without opening: focus loss,
-- geometry invalidation, and HUD capture cancellation share this seam.
function FieldSession:cancelPendingMenu()
  self._pendingMenuRequest = nil
  -- Focus/reset shares this seam: a pending route never survives them.
  self:cancelNavigation()
end

-- Returns accepted-edge feedback after the same menu request opens.
---@return { source: string, accepted: boolean }?
function FieldSession:takeMenuAcknowledgementOutcome()
  local outcome = self._menuAcknowledgementOutcome
  self._menuAcknowledgementOutcome = nil
  return outcome
end

---@param source string? feedback source attached to the admitted input edge
function FieldSession:_acknowledgeMenu(source)
  if source ~= nil then
    self._menuAcknowledgementOutcome = { source = source, accepted = true }
  end
end

-- The traversal-mode flags every interaction snapshot carries, live and
-- speculative alike: whether the avatar surfs, and whether Surf is usable
-- (Fog badge held and a party mon knowing it). One helper so the live
-- Action branch and the planner's speculative facing queries cannot
-- diverge. Declared before the navigation seam because the speculative
-- query below closes over it.
---@param self FieldSession
---@return boolean surfing
---@return boolean surfAllowed
---@return boolean onBridge the avatar's on-bridge flag
local function surfFlags(self)
  local avatar = self.playerAvatar
  local surfing = avatar ~= nil and avatar:durableState() == "surfing"
  local surfAllowed = self.progression ~= nil
    and self.partyKnowsMove ~= nil
    and self.progression:hasBadge("fog")
    and self.partyKnowsMove("SURF")
  local onBridge = self.player ~= nil and self.player.onBridge == true
  return surfing, surfAllowed, onBridge
end

-- Queues one stable tap-navigation target from the field gesture owner.
-- Planning waits for the next idle ordinary tick; a malformed target is
-- refused without disturbing live play.
---@param target FieldPickerTarget stable picker target
---@return boolean true when the request was admitted
function FieldSession:requestNavigation(target)
  if self._navigation == nil then
    return false
  end
  return self._navigation:request(target)
end

-- Retires any pending tap-navigation route without touching gameplay
-- state: manual input, owner changes, focus, and teardown share this seam.
function FieldSession:cancelNavigation()
  if self._navigation ~= nil then
    self._navigation:cancel()
  end
end

-- The active request's neutral destination marker triple, or nil when no
-- request is active. The gesture owner reprojects it onto the eligible
-- frame and hides it when unpresentable.
---@return FieldPickerMarker?
function FieldSession:navigationMarker()
  if self._navigation == nil then
    return nil
  end
  return self._navigation:markerTarget()
end

-- Consumes a terminal no-route result for the current navigation request.
---@return boolean failed
function FieldSession:takeNavigationFailure()
  return self._navigation ~= nil and self._navigation:takeFailure() or false
end

-- Read-only semantic classification of one geometry candidate for touch
-- release: warp, interaction, terminal, or none. Borrows the current
-- navigation query plus the planner's approach owner; never moves the
-- player, never writes flags, never plans a route, never retains.
---@param target FieldPickerTarget stable geometry target
---@return FieldNavigationClassification classification
function FieldSession:inspectNavigationTarget(target)
  if type(target) ~= "table" then
    return { kind = "none" }
  end
  if target.kind ~= "tile" and target.kind ~= "actor" and target.kind ~= "uncovered" then
    return { kind = "none" }
  end
  if type(target.fieldX) ~= "number" or target.fieldX % 1 ~= 0 then
    return { kind = "none" }
  end
  if type(target.fieldZ) ~= "number" or target.fieldZ % 1 ~= 0 then
    return { kind = "none" }
  end
  if target.kind == "actor" and type(target.actorId) ~= "string" then
    return { kind = "none" }
  end
  if self.currentMap == nil then
    return { kind = "none" }
  end
  return FieldNavigation.classifyTarget(self:_navigationQuery(), target)
end

-- Whether a tile carries an unrelated warp, the only terminal the planner
-- never routes through; only an intended goal may end on one. Coordinate
-- scene events are ordinary traversable terrain: crossing one activates its
-- script through the completed-step path.
---@param fieldX integer
---@param fieldZ integer
---@return boolean
function FieldSession:_navigationIsTerminal(fieldX, fieldZ)
  local events = self.currentMap.fieldData.events
  if events ~= nil then
    for _, warp in ipairs(events.warps or {}) do
      if warp.x == fieldX and warp.z == fieldZ then
        return true
      end
    end
  end
  return false
end

-- Whether a tile carries the counter metatile (behavior 128): objects
-- behind it answer the Action button across it. A malformed speculative
-- tile (outside coverage) is no counter; genuine faults still propagate.
---@param fieldX integer
---@param fieldZ integer
---@return boolean?
function FieldSession:_navigationIsCounterTile(fieldX, fieldZ)
  local map = self.currentMap
  local ok, localX, localZ = pcall(FieldCoordinates.fieldToLocal, map, fieldX, fieldZ)
  if not ok then
    return nil
  end
  local collision = map.collision
  if collision == nil or type(collision.getLocal) ~= "function" then
    return nil
  end
  local okCell, cell = pcall(collision.getLocal, collision, localX, localZ)
  if not okCell or type(cell) ~= "table" then
    return nil
  end
  return cell.behavior == MetatileBehavior.BEHAVIOR.COUNTER
end

-- Shared input-path probe with the existing out-of-coverage policy: a
-- speculative stand outside permission coverage is no trigger; genuine
-- trigger faults still propagate.
---@param self FieldSession
---@param standX integer
---@param standZ integer
---@param facing string
---@return TransitionTrigger? trigger
local function inputTriggerAt(self, standX, standZ, facing)
  local ok, trigger = pcall(TransitionTrigger.inputPath, self.currentMap, standX, standZ, facing)
  ---@cast trigger unknown
  if not ok then
    if Errors.is(trigger) and trigger.code == FieldErrors.FIELD_COORDINATES_OUT_OF_COVERAGE then
      return nil
    end
    error(trigger, 0)
  end
  return trigger
end

-- Shared step-path probe with the same policy: a speculative tile outside
-- permission coverage never triggers.
---@param self FieldSession
---@param fieldX integer
---@param fieldZ integer
---@param facing string
---@return TransitionTrigger? trigger
local function stepTriggerAt(self, fieldX, fieldZ, facing)
  local ok, trigger = pcall(TransitionTrigger.stepPath, self.currentMap, fieldX, fieldZ, facing)
  ---@cast trigger unknown
  if not ok then
    if Errors.is(trigger) and trigger.code == FieldErrors.FIELD_COORDINATES_OUT_OF_COVERAGE then
      return nil
    end
    error(trigger, 0)
  end
  return trigger
end

-- Whether stepping from an adjacent stand in the given direction would
-- consume the tapped tile as an intended directional entry. A malformed
-- speculative stand (outside coverage) is no entry; genuine trigger
-- faults still propagate.
---@param standX integer
---@param standZ integer
---@param direction string
---@param targetX integer
---@param targetZ integer
---@return boolean
function FieldSession:_navigationIntendedEntry(standX, standZ, direction, targetX, targetZ)
  local trigger = inputTriggerAt(self, standX, standZ, direction)
  return trigger ~= nil and trigger.warp ~= nil and trigger.warp.x == targetX and trigger.warp.z == targetZ
end

-- The resident terrain sample at a speculative stand's tile center: the
-- first covering plate and its height, or nil when the stand has no
-- resident walkable surface. Out-of-coverage stands are ineligible, never
-- fabricated. Genuine faults still propagate.
---@param fieldX integer
---@param fieldZ integer
---@return { surfaceId: integer, worldY: number }? sample
function FieldSession:_navigationStandSample(fieldX, fieldZ)
  local map = self.currentMap
  if map == nil or map.terrain == nil or type(map.terrain.candidatesAt) ~= "function" then
    return nil
  end
  local okLocal, localX, localZ = pcall(FieldCoordinates.fieldToLocal, map, fieldX, fieldZ)
  if not okLocal then
    if
      Errors.is(localX)
      and (
        localX.code == FieldErrors.FIELD_COORDINATES_OUT_OF_COVERAGE
        or localX.code == FieldErrors.FIELD_COORDINATES_INVALID
      )
    then
      return nil
    end
    error(localX, 0)
  end
  if type(localX) ~= "number" or type(localZ) ~= "number" then
    return nil
  end
  local centerX = localX + FieldCoordinates.TILE_CENTER_OFFSET
  local centerZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET
  local plates = map.terrain:candidatesAt(centerX, centerZ)
  if type(plates) ~= "table" or type(plates[1]) ~= "table" or type(plates[1].id) ~= "number" then
    return nil
  end
  local okHeight, height = pcall(function()
    return map.terrain:sampleHeight(plates[1].id, centerX, centerZ)
  end)
  if not okHeight or type(height) ~= "number" then
    return nil
  end
  return { surfaceId = plates[1].id, worldY = height }
end

-- The production interaction answer for a speculative stand cell: the same
-- resolver, snapshot fields, and surf flags the live Action branch uses,
-- never a second adjacency rule.
---@param fieldX integer
---@param fieldZ integer
---@param surfaceId integer
---@param worldY number
---@param facing string
---@return InteractionIntent? intent
function FieldSession:_navigationResolveIntent(fieldX, fieldZ, surfaceId, worldY, facing)
  local surfing, surfAllowed, onBridge = surfFlags(self)
  return self.interactions:resolve({
    runtimeMap = self.currentMap,
    fieldX = fieldX,
    fieldZ = fieldZ,
    surfaceId = surfaceId,
    worldY = worldY,
    facing = facing,
    surfing = surfing,
    surfAllowed = surfAllowed,
    onBridge = onBridge,
    safari = self.safariInteractionFacts ~= nil and self.safariInteractionFacts() or nil,
    tick = self.tick + 1,
  })
end

-- Re-resolves a stable source identity to the current resident surface:
-- the picked composite id belongs to the previous region after a seamless
-- rebase. Nil when the tile has no current surface (then the goal matches
-- the cell without surface identity rather than inventing one).
---@param fieldX integer
---@param fieldZ integer
---@param cellKey string?
---@param sourceSurfaceId integer?
---@return integer?
function FieldSession:_navigationResolveSurface(fieldX, fieldZ, cellKey, sourceSurfaceId)
  local map = self.currentMap
  ---@cast map unknown
  if cellKey == nil or map.projectPhysicalPoint == nil then
    return nil
  end
  local ok, point = pcall(map.projectPhysicalPoint, map, fieldX, fieldZ, cellKey, sourceSurfaceId)
  if ok and point ~= nil then
    return point.surfaceId
  end
  return nil
end

-- The live tile of a presented actor, or nil when it is gone, hidden, or
-- the actor owner has no by-id lookup. Never the visual pick position:
-- approaches always resolve against current occupancy.
---@param actorId string
---@return FieldPickerActorTile? live tile { fieldX, fieldZ, worldY? }
function FieldSession:_navigationActorTile(actorId)
  local actors = self.actors
  if actors == nil or type(actors.getById) ~= "function" then
    return nil
  end
  local actor = actors:getById(actorId)
  if actor == nil then
    return nil
  end
  if type(actor.numericState) == "function" then
    local state = actor:numericState()
    if type(state) == "table" and type(state.fieldX) == "number" and type(state.fieldZ) == "number" then
      local surfaceId = state.hasSurfaceId == 1 and state.surfaceId or nil
      if type(surfaceId) ~= "number" then
        surfaceId = nil
      end
      return { fieldX = state.fieldX, fieldZ = state.fieldZ, worldY = state.worldY, surfaceId = surfaceId }
    end
    return nil
  end
  local placed = actor --[[@as { fieldX: number?, fieldZ: number?, worldY: number?, surfaceId: number? }]]
  if type(placed.fieldX) == "number" and type(placed.fieldZ) == "number" then
    local surfaceId = type(placed.surfaceId) == "number" and placed.surfaceId or nil
    return { fieldX = placed.fieldX, fieldZ = placed.fieldZ, worldY = placed.worldY, surfaceId = surfaceId }
  end
  return nil
end

-- The live planner query context: read-only world views plus the
-- production resolver wrapped for speculative facing queries. No movement
-- commits, no script dispatch, no state retention past the tick.
---@return FieldNavigationQuery live planner query context
function FieldSession:_navigationQuery()
  local player = self.player
  local avatar = self.playerAvatar
  local mode = nil
  if avatar ~= nil and type(avatar.durableState) == "function" and avatar:durableState() == "surfing" then
    mode = "surfing"
  end
  local function queryIsTerminal(fieldX, fieldZ)
    return self:_navigationIsTerminal(fieldX, fieldZ)
  end
  local function queryIsIntendedEntry(standX, standZ, direction, targetX, targetZ)
    return self:_navigationIntendedEntry(standX, standZ, direction, targetX, targetZ)
  end
  local function queryResolveIntent(fieldX, fieldZ, surfaceId, worldY, facing)
    return self:_navigationResolveIntent(fieldX, fieldZ, surfaceId, worldY, facing)
  end
  local function queryResolveSurface(fieldX, fieldZ, cellKey, sourceSurfaceId)
    return self:_navigationResolveSurface(fieldX, fieldZ, cellKey, sourceSurfaceId)
  end
  local function queryActorTile(actorId)
    return self:_navigationActorTile(actorId)
  end
  local function queryStandSample(fieldX, fieldZ)
    return self:_navigationStandSample(fieldX, fieldZ)
  end
  local function queryInputWarp(standX, standZ, facing)
    return self:_navigationWarpProbe("input", standX, standZ, facing)
  end
  local function queryStepWarp(fieldX, fieldZ, facing)
    return self:_navigationWarpProbe("step", fieldX, fieldZ, facing)
  end
  local function queryPartnerActorId()
    local actors = self.actors
    if actors == nil or type(actors.partnerId) ~= "function" then
      return nil
    end
    return actors:partnerId()
  end
  local function queryResolveDirection(direction)
    local trigger = self:_navigationInputTrigger(direction)
    if trigger ~= nil then
      local goal = self._navigation ~= nil and self._navigation.goal or nil
      if
        goal ~= nil
        and goal.kind == "entry"
        and trigger.warp ~= nil
        and trigger.warp.x == goal.targetX
        and trigger.warp.z == goal.targetZ
      then
        return { kind = "trigger", fieldX = trigger.warp.x, fieldZ = trigger.warp.z, surfaceId = player.surfaceId }
      end
      return nil
    end
    local step = player:resolveStep(direction)
    if step ~= nil then
      return { kind = "step", fieldX = step.fieldX, fieldZ = step.fieldZ, surfaceId = step.surfaceId }
    end
    -- While surfing, the shore refuses ordinary steps so the session can
    -- arbitrate the disembark task, but tap navigation still drives that
    -- final shore edge through the ordinary input path (which the session
    -- converts into the task).
    if player.resolveDisembarkStep ~= nil then
      local shore = player:resolveDisembarkStep(direction)
      if shore ~= nil then
        return { kind = "step", fieldX = shore.fieldX, fieldZ = shore.fieldZ, surfaceId = shore.surfaceId }
      end
    end
    return nil
  end
  local function queryLiveIntendedEntry(direction, targetX, targetZ)
    local trigger = self:_navigationInputTrigger(direction)
    return trigger ~= nil and trigger.warp ~= nil and trigger.warp.x == targetX and trigger.warp.z == targetZ
  end
  local function queryLiveWarpTarget(direction)
    local trigger = self:_navigationInputTrigger(direction)
    if trigger ~= nil and trigger.warp ~= nil then
      return { fieldX = trigger.warp.x, fieldZ = trigger.warp.z }
    end
    return nil
  end
  local function queryIsCounterTile(fieldX, fieldZ)
    return self:_navigationIsCounterTile(fieldX, fieldZ)
  end
  return {
    idle = true,
    player = {
      fieldX = player.fieldX,
      fieldZ = player.fieldZ,
      surfaceId = player.surfaceId,
      worldY = player.worldY,
      facing = player.facing,
    },
    map = self.currentMap,
    mapId = self.currentMap.mapId,
    occupancy = player.occupancy,
    mode = mode,
    isTerminal = queryIsTerminal,
    isIntendedEntry = queryIsIntendedEntry,
    resolveIntent = queryResolveIntent,
    resolveSurface = queryResolveSurface,
    actorTile = queryActorTile,
    standSample = queryStandSample,
    inputWarp = queryInputWarp,
    stepWarp = queryStepWarp,
    partnerActorId = queryPartnerActorId,
    resolveDirection = queryResolveDirection,
    isLiveIntendedEntry = queryLiveIntendedEntry,
    liveWarpTarget = queryLiveWarpTarget,
    isCounterTile = queryIsCounterTile,
  }
end

-- Retail FieldInput_Update admits stationary input only on a settled avatar;
-- forced movement owns the idle updates between its committed steps too.
---@param self FieldSession
---@return boolean stationary
local function playerStationary(self)
  return self.player.motion == "idle" and not self.player:isForcedMoving()
end

-- Admits at most one controller intent into a local effective ordinary-input
-- snapshot before the normal movement/action branch. Physical input wins
-- outright; modal, transition, and ownership changes retire the route; a
-- busy player keeps its committed motion with no auto edge. The physical
-- FieldInput snapshot is never mutated and no auto edge reaches the
-- script scheduler or modal arbitration: the merged snapshot only feeds
-- the ordinary tail below.
---@param inputSnapshot FieldInput.Snapshot physical fixed-tick input snapshot
---@param foregroundActive boolean
---@param inputSuppressedThisTick boolean
---@return FieldInput.Snapshot effective ordinary-input snapshot
function FieldSession:_admitNavigationIntent(inputSnapshot, foregroundActive, inputSuppressedThisTick)
  local navigation = self._navigation
  if navigation == nil or not navigation:isActive() then
    return inputSnapshot
  end
  if
    inputSnapshot.pressedDirection ~= nil
    or inputSnapshot.heldDirection ~= nil
    or inputSnapshot.actionPressed == true
    or inputSnapshot.actionDown == true
    or inputSnapshot.cancelPressed == true
    or inputSnapshot.cancelDown == true
    or inputSnapshot.menuPressed == true
    or inputSnapshot.menuDown == true
    or inputSnapshot.registeredSlotPressed ~= nil
  then
    navigation:cancel()
    return inputSnapshot
  end
  if foregroundActive or inputSuppressedThisTick or self.transition.phase ~= FieldTransition.PHASES.idle then
    navigation:cancel()
    return inputSnapshot
  end
  if not playerStationary(self) then
    return inputSnapshot
  end
  local intent = navigation:nextIntent(self:_navigationQuery())
  if intent == nil then
    return inputSnapshot
  end
  local merged = {}
  for key, value in pairs(inputSnapshot) do
    merged[key] = value
  end
  if intent.direction ~= nil then
    merged.pressedDirection = intent.direction
    merged.heldDirection = nil
  elseif intent.turn ~= nil then
    self.player:turn(intent.turn)
  elseif intent.action == true then
    merged.actionPressed = true
  end
  self._navigationDroveTick = true
  return merged
end

-- Marks the application battle lifetime: while active, player input never
-- initiates movement or opens the Start Menu, so decisions owned by the
-- battle cannot leak through to the field. Ambient actors and the script
-- scheduler keep stepping (the launching script itself stays blocked on
-- its battle task); only player initiation is gated.
---@param active boolean
function FieldSession:setBattleActive(active)
  self.battleActive = active == true
end

---@return boolean
function FieldSession:isBattleActive()
  return self.battleActive == true
end

-- Marks the presented foreground hold: while active, ordinary field
-- player/NPC/world gameplay advancement freezes but the script
-- scheduler, overworld lifecycle, and audio clocks keep their ticks, so
-- a launching script still polls its blocked battle task. This never
-- touches the ambient battle flag, which keeps its player-only meaning
-- outside the presented envelope.
---@param active boolean
function FieldSession:setForegroundHold(active)
  local holding = active == true
  if holding and not self.foregroundHold then
    -- Rising edge only: battle admission arrives on the commit tick with a
    -- settled avatar, so a moving player here is a composition fault, not a
    -- walk to cancel. Repeats stay idempotent and never resample the camera.
    assert(self.player.motion == "idle", "a foreground hold settles a committed idle tile")
    settleHeldPairs(self)
  end
  self.foregroundHold = holding
end

---@return boolean
function FieldSession:isForegroundHoldActive()
  return self.foregroundHold == true
end

-- The one session-owned ordinary-input admission for ambient sight: true only
-- when no transition, entry, suspension, or modal owns the tick against
-- ordinary field work. Trainer selection hangs off this boundary (not a
-- parallel predicate) so Start Menu, foreground hold, PC/Mart/Kurt Box,
-- script-owned modals, and an absent world refuse sight exactly like they
-- refuse the player's own step.
---@return boolean
function FieldSession:admitsTrainerSight()
  if self.transition.phase ~= FieldTransition.PHASES.idle then
    return false
  end
  if self.mapEntryController ~= nil and self.mapEntryController:isActive() then
    return false
  end
  if self:_gameplaySuspended() then
    return false
  end
  if self.applicationHost ~= nil and self.applicationHost:isActive() then
    return false
  end
  if self.kurtBoxHost ~= nil and self.kurtBoxHost:isBrowseActive() then
    return false
  end
  if not self:isRoamingFree() then
    return false
  end
  if self.yesNoHost ~= nil and self.yesNoHost:isModal() then
    return false
  end
  if self.starterChoice ~= nil and self.starterChoice:isActive() then
    return false
  end
  if self.partySelection ~= nil and self.partySelection:isActive() then
    return false
  end
  if self.martHost ~= nil and self.martHost:isActive() then
    return false
  end
  if self.bankHost ~= nil and self.bankHost:isActive() then
    return false
  end
  if self.monNaming ~= nil and self.monNaming:isActive() then
    return false
  end
  if self.pcApplications ~= nil and self.pcApplications:isActive() then
    return false
  end
  if self.easyChatScriptHost ~= nil and self.easyChatScriptHost:isActive() then
    return false
  end
  if self.safariAreaCustomizerScriptHost ~= nil and self.safariAreaCustomizerScriptHost:isActive() then
    return false
  end
  if self.safariDecorationScriptHost ~= nil and self.safariDecorationScriptHost:isActive() then
    return false
  end
  if self.voltorbFlipScriptHost ~= nil and self.voltorbFlipScriptHost:isActive() then
    return false
  end
  if self.alphInscriptionHost ~= nil and self.alphInscriptionHost:isActive() then
    return false
  end
  if self.photoCaptureHost ~= nil and self.photoCaptureHost:isActive() then
    return false
  end
  if self.alphPuzzleHost ~= nil and self.alphPuzzleHost:isActive() then
    return false
  end
  if self.unownReportHost ~= nil and self.unownReportHost:isActive() then
    return false
  end
  return true
end

-- Reports the latest completed step no higher-priority owner claimed,
-- exactly once. Turning, bumping, interpolation, and steps consumed by
-- a coordinate script, warp, zone change, modal, or battle launch never
-- surface; re-entering a tile on a later committed movement reports anew
-- under a distinct serial.
---@return table<string, unknown>? { serial, fieldX, fieldZ, surfaceId, cellKey, sourceSurfaceId }
function FieldSession:takeCommittedStep()
  local step = self._committedStep
  self._committedStep = nil
  return step
end

---@param self FieldSession
function FieldSession:_recordCommittedStep()
  self._committedStepSerial = self._committedStepSerial + 1
  self._committedStep = {
    serial = self._committedStepSerial,
    fieldX = self.player.fieldX,
    fieldZ = self.player.fieldZ,
    surfaceId = self.player.surfaceId,
    cellKey = self.player.committedSourceCellKey,
    sourceSurfaceId = self.player.committedSourceSurfaceId,
  }
end

---@return boolean true while ordinary gameplay advancement stays suspended
function FieldSession:_gameplaySuspended()
  if self.foregroundHold == true then
    return true
  end
  return self.overworld ~= nil and not self.overworld:isPresent()
end

-- A seamless connection never leaves the world: it stays outside the fade
-- transition and remains presentable for its whole lifecycle. Only a full
-- entry hides the destination until it has been presented.
function FieldSession:destinationWorldPresentable()
  return self.mapEntryController:destinationWorldPresentable()
end

function FieldSession:acknowledgeDestinationPresentation()
  self.mapEntryController:acknowledgeDestinationPresentation()
end

function FieldSession:actorTarget()
  return { x = self.player.worldX, y = self.player.worldY, z = self.player.worldZ }
end

local function isForegroundActive(scheduler)
  return foregroundEnvironmentId(scheduler) ~= nil
end

-- Whether a runtime-owned application script owns the foreground: the
-- field-move entries and their menu scripts drive the field without taking
-- the interaction claim, so the ownership facts above cannot name them.
-- The trigger category is the contract; every application root today is a
-- field-move or sweet-scent task host, and none of them read raw
-- directional input (modal companions ride the UI-event lane instead).
local function isApplicationForeground(scheduler)
  local trigger = scheduler:foregroundTrigger()
  return type(trigger) == "table" and trigger.type == "application"
end

-- Combined ownership: explicit lock OR field-interaction claim. This is the
-- one fact that gates manual player-input initiation and Start Menu opening;
-- foreground identity alone (`isForegroundActive`) remains a separate,
-- narrower application/menu-lane concern.
local function isPlayerInputOwned(scheduler)
  return playerInputOwned(scheduler)
end

-- Whether a higher-priority field owner holds the tick against an ambient
-- incoming call: battles, held presentation, transitions, modals, script
-- input ownership, foreground scripts, and script-owned choice surfaces.
-- A script running its own phone child holds input here too, so its
-- authorized task path stays out of the ambient gate by construction.
---@param self FieldSession
---@return boolean
function FieldSession:_phoneClaimed()
  if self.battleActive or self.foregroundHold then
    return true
  end
  if self.transition.phase ~= FieldTransition.PHASES.idle then
    return true
  end
  if self.dialogue:isModal() or self.signpost:isModal() then
    return true
  end
  if self.menuHost:isModal() or self.contextChoice:isActive() then
    return true
  end
  if self.applicationHost:isActive() then
    return true
  end
  local function hostModal(host)
    return host ~= nil and type(host.isActive) == "function" and host:isActive()
  end
  if hostModal(self.yesNoHost) or hostModal(self.starterChoice) or hostModal(self.partySelection) then
    return true
  end
  if hostModal(self.martHost) or hostModal(self.bankHost) or hostModal(self.monNaming) then
    return true
  end
  if hostModal(self.pcApplications) then
    return true
  end
  if hostModal(self.pokegearApplications) or self.fieldCallHandle ~= nil then
    return true
  end
  local easyChatHost = self.easyChatScriptHost
  if easyChatHost ~= nil and hostModal(easyChatHost) then
    return true
  end
  local safariCustomizerHost = self.safariAreaCustomizerScriptHost
  if safariCustomizerHost ~= nil and hostModal(safariCustomizerHost) then
    return true
  end
  local safariDecorationHost = self.safariDecorationScriptHost
  if safariDecorationHost ~= nil and hostModal(safariDecorationHost) then
    return true
  end
  local voltorbFlipHost = self.voltorbFlipScriptHost
  if voltorbFlipHost ~= nil and hostModal(voltorbFlipHost) then
    return true
  end
  local alphInscriptionHost = self.alphInscriptionHost
  if alphInscriptionHost ~= nil and hostModal(alphInscriptionHost) then
    return true
  end
  local photoCaptureHost = self.photoCaptureHost
  if photoCaptureHost ~= nil and hostModal(photoCaptureHost) then
    return true
  end
  local alphPuzzleHost = self.alphPuzzleHost
  if alphPuzzleHost ~= nil and hostModal(alphPuzzleHost) then
    return true
  end
  local unownReportHost = self.unownReportHost
  if unownReportHost ~= nil and hostModal(unownReportHost) then
    return true
  end
  if isPlayerInputOwned(self.scriptScheduler) or isForegroundActive(self.scriptScheduler) then
    return true
  end
  return false
end

-- Offers one field tick to the ambient incoming-call collaborator: a
-- claimed tick resets an ambient ring, every unclaimed tick runs the ring
-- tone, and only a stationary tick may evaluate a new call, so the banner
-- never starts mid-step. Absent collaborators cost nothing. A forced
-- source trigger answers itself: the collaborator stages its caller and
-- starts the source scene script, which then owns the field until the
-- call returns.
---@param self FieldSession
---@param claimed boolean
---@param stationary boolean
local function offerPhoneOpportunity(self, claimed, stationary)
  local collaborator = self.incomingCalls
  if collaborator == nil then
    return
  end
  collaborator:onOpportunity({
    mapId = self.currentMap.mapId,
    movementState = stationary and "none" or "moving",
    higherPriorityClaimed = claimed,
  })
end

-- The idle-boundary gate for the Start Menu open edge: the menu may open
-- only at a settled field boundary -- player idle, transition idle, no
-- dialogue/signpost/script menu/context choice, no active foreground
-- script owner, no script-owned companion call, and no explicit player
-- input lock. Any non-idle player motion means "not idle"; the active
-- application branch above has already returned before this code runs.
---@return boolean
local function canOpenStartMenu(self)
  return playerStationary(self) and self.transition.phase == FieldTransition.PHASES.idle and self:isRoamingFree()
end

-- Whether nothing but the player's own roaming holds the field: no dialogue,
-- signpost, script menu or choice, foreground or input-owning script,
-- Pokegear, or battle. Walking and map transitions do not count as held.
---@return boolean
function FieldSession:isRoamingFree()
  local pokegearBusy = self.pokegearApplications ~= nil and self.pokegearApplications:isActive()
  return not self.dialogue:isModal()
    and not self.signpost:isModal()
    and not self.menuHost:isModal()
    and not self.contextChoice:isActive()
    and not isForegroundActive(self.scriptScheduler)
    and not isPlayerInputOwned(self.scriptScheduler)
    and not pokegearBusy
    and not self.battleActive
end

function FieldSession:_advanceTick()
  local entranceInput = self._tickScratch.entranceInput
  entranceInput.map = self.currentMap
  entranceInput.player = self.player
  entranceInput.transition.ownsField = self.transition.phase == FieldTransition.PHASES.idle
  self.fieldEntranceIndicator:updateFixed(entranceInput)
  self.tick = self.tick + 1
end

-- Every live object on the actor world's current map owns the held effect it
-- stepped into, plus the player. Reuses one owner record per actor across
-- ticks so a stationary field allocates nothing.
---@param self FieldSession
---@return table<string, { fieldX: integer, fieldZ: integer, facing: string }>
function FieldSession:_collectTerrainOwners()
  local owners = self._tickScratch.terrainOwners
  for key in pairs(owners) do
    owners[key] = nil
  end
  local playerOwner = self._tickScratch.terrainInput
  playerOwner.fieldX = self.player.fieldX
  playerOwner.fieldZ = self.player.fieldZ
  playerOwner.facing = self.player.facing
  owners.player = playerOwner
  local mapId = self.actors.currentMapId
  if mapId == nil then
    return owners
  end
  local records = self._tickScratch.terrainOwnerRecords
  for _, actor in ipairs(self.actors:actorsOf(mapId)) do
    local record = records[actor.actorId]
    if record == nil then
      record = { fieldX = 0, fieldZ = 0, facing = "south" }
      records[actor.actorId] = record
    end
    local state = actor:numericState()
    record.fieldX = state.fieldX
    record.fieldZ = state.fieldZ
    record.facing = actor.facing
    owners[actor.actorId] = record
  end
  for actorId in pairs(records) do
    if owners[actorId] == nil then
      records[actorId] = nil
    end
  end
  return owners
end

-- Publish one committed tile step as that stepping object's source terrain
-- responses at its own tile (MapObject_SpawnStepStartEffects), including the
-- tile behind a large east/west-facing follower.
---@param step { fieldX: integer, fieldZ: integer, worldY: number, facing: string, cellKey: string?, sourceSurfaceId: integer?, large: boolean? }
---@param ownerKey string
function FieldSession:_emitStepResponses(step, ownerKey)
  if self.terrainEffects == nil or self.currentMap.collision == nil then
    return
  end
  local responses = require("libs.hgss.src.world.FieldTerrainResponse").resolveActorStep({
    map = self.currentMap,
    fieldX = step.fieldX,
    fieldZ = step.fieldZ,
    worldY = step.worldY,
    facing = step.facing,
    cellKey = step.cellKey,
    sourceSurfaceId = step.sourceSurfaceId,
    large = step.large,
  })
  for _, response in ipairs(responses) do
    response.ownerKey = ownerKey
  end
  self.terrainEffects:emitAll(responses)
end

-- Publish every map-object tile step committed since the previous drain. An
-- invisible object spawns no presentation response (the source hides its
-- billboard); the effect otherwise belongs to the object that stepped, so it
-- holds and releases on that object's own displacement. The composition calls
-- this again after its own post-session actor reconciliation; the drain is
-- idempotent.
function FieldSession:emitCommittedActorSteps()
  local steps = self.actors:takeCommittedSteps()
  if steps == nil then
    return
  end
  for _, step in ipairs(steps) do
    if step.visible then
      self:_emitStepResponses(step, step.actorId)
    end
  end
end

-- Publish every player tile step this tick. Ordinary input steps, jumps,
-- planned traversal, and scripted walks all reach this one owner.
function FieldSession:_emitCommittedPlayerSteps()
  local steps = self.player:takeCommittedTerrainSteps()
  if steps == nil then
    return
  end
  for _, step in ipairs(steps) do
    self:_emitStepResponses(step, "player")
  end
end

-- The terrain sounds of the ordinary input movement this tick started: the
-- wall-bump thud, terrain splashes and rustles, and the footstep.
function FieldSession:_playInputMovementSounds()
  local start = self.player:takeInputMovementStart()
  if start == nil or self.audio == nil then
    return
  end
  local cues = self._stepSounds:cues(self.currentMap, start)
  if start.kind == "bump" and self.gymMechanism ~= nil and start.traversal == "walking" then
    -- PlayerAvatar_FootStep's blocked path, on foot only: while the
    -- Fuchsia kind is installed its wall verdict replaces the generic
    -- thud on the tile the player bumped into. Bicycle and surf bumps
    -- keep the thud without asking, a ledge bump never asks, and a
    -- warp-tile bump carries no thud cue at all, so it stays silent and
    -- asks nothing (no verdict side effects on a silent bump).
    local thudIndex = nil
    for index = #cues, 1, -1 do
      local cue = cues[index]
      if cue.sequence == "SEQ_SE_DP_WALL_HIT" and not cue.footstep then
        thudIndex = index
        break
      end
    end
    local ledge = type(self.player.stepDecision) == "function"
      and self.player:stepDecision(start.direction).kind == "ledge_jump"
    if thudIndex ~= nil and not ledge then
      local delta = assert(DIRECTION_DELTAS[start.direction], "bump direction required")
      local verdict = self.gymMechanism:fuchsiaBumpCue(start.fieldX + delta.x, start.fieldZ + delta.z)
      if verdict.handled == true then
        if verdict.sequence ~= nil then
          cues[thudIndex].sequence = verdict.sequence
        else
          -- A still-playing Fuchsia wall flash answers silently.
          table.remove(cues, thudIndex)
        end
      end
    end
  end
  for _, cue in ipairs(cues) do
    if cue.footstep then
      self.audio:playFootstep(cue.sequence, cue.fieldBank == true)
    else
      self.audio:play(cue.sequence)
    end
  end
end

-- The spin-slide task's publications for this tick: its loop sound starts
-- and stops with the task (SpinSlide_Start/SpinSlide_Free), and each tile
-- that directs the slide flashes its Viridian arrow through the gym
-- mechanism (ViridianGymmick_HandleTileAction at the spin start and at
-- every directing tile).
function FieldSession:_drainSpinSlideEvents()
  local events = self.player:takeSpinSlideEvents()
  if events == nil then
    return
  end
  for _, event in ipairs(events) do
    if event.kind == "start" then
      if self.audio ~= nil then
        self.audio:play("SEQ_SE_DP_F209")
      end
      if self.gymMechanism ~= nil and event.behavior ~= nil then
        self.gymMechanism:noteViridianSlide(event.behavior)
      end
    elseif event.kind == "tile" then
      if self.gymMechanism ~= nil and event.behavior ~= nil then
        self.gymMechanism:noteViridianSlide(event.behavior)
      end
    elseif event.kind == "stop" and self.audio ~= nil and type(self.audio.stopSequenceWithFade) == "function" then
      self.audio:stopSequenceWithFade("SEQ_SE_DP_F209", 0)
    end
  end
end

function FieldSession:_emitTerrainResponse()
  if not self.terrainEffects then
    return
  end
  -- A scene-less logical halo carries no collision grid: there is no tile
  -- terrain to respond to until its visual map realizes.
  if self.currentMap.collision == nil then
    return
  end
  local origin = assert(self.currentMap.coordinateOrigin, "terrain response map origin is required")
  local localX, localZ = self.player.fieldX - origin.x, self.player.fieldZ - origin.z
  local cell = self.currentMap.collision:getLocal(localX, localZ)
  local terrainResponseInput = self._tickScratch.terrainResponseInput
  terrainResponseInput.committed = true
  terrainResponseInput.direction = self.player.facing
  local destination = terrainResponseInput.destination
  destination.behavior = cell.behavior
  destination.fieldX = self.player.fieldX
  destination.fieldZ = self.player.fieldZ
  destination.worldY = self.player.worldY
  destination.originY = self.currentMap.physicalOrigin and self.currentMap.physicalOrigin.y or 0
  destination.cellKey = self.player.committedSourceCellKey
  destination.sourceSurfaceId = self.player.committedSourceSurfaceId
  local responses = require("libs.hgss.src.world.FieldTerrainResponse").resolve(terrainResponseInput)
  for _, response in ipairs(responses) do
    response.ownerKey = "player"
  end
  self.terrainEffects:emitAll(responses)
end

local function resolveCoordinate(self)
  return self.eventResolver.resolveCoordinate(self.currentMap, self.player, self.eventState)
end

local function resolveCoordinateAhead(self, direction)
  local offset = assert(DIRECTION_DELTAS[direction], "coordinate probe direction required")
  local probe = self._tickScratch.coordinateProbe
  probe.fieldX = self.player.fieldX + offset.x
  probe.fieldZ = self.player.fieldZ + offset.z
  probe.facing = direction
  return self.eventResolver.resolveCoordinate(self.currentMap, probe, self.eventState)
end

local function hasCoordinateAhead(self, direction)
  local offset = assert(DIRECTION_DELTAS[direction], "coordinate probe direction required")
  local targetX = self.player.fieldX + offset.x
  local targetZ = self.player.fieldZ + offset.z
  local events = self.currentMap.fieldData.events and self.currentMap.fieldData.events.coordinates or {}
  for _, event in ipairs(events) do
    if
      targetX >= event.x
      and targetX < event.x + event.width
      and targetZ >= event.z
      and targetZ < event.z + event.height
    then
      return true
    end
  end
  return false
end

-- Resolves only the input-trigger path that outranks ordinary movement.
-- Navigation and live manual input share the same coordinate and
-- suppression gates so a planned edge cannot be consumed by another warp.
-- An explicit warp trigger always outranks the inferred zone seam: the
-- facing-trigger path never steps, so the boundary can never complete a
-- crossing for a press the trigger admits.
---@param direction FieldDirection
---@return TransitionTrigger?
function FieldSession:_navigationInputTrigger(direction)
  if resolveCoordinateAhead(self, direction) ~= nil or hasCoordinateAhead(self, direction) then
    return nil
  end
  local trigger = TransitionTrigger.inputPath(self.currentMap, self.player.fieldX, self.player.fieldZ, direction)
  if
    trigger ~= nil
    and trigger.warp ~= nil
    and trigger.kind ~= "directional"
    and WarpSystem.isSuppressed(self.transition.suppression, self.currentMap.mapId, trigger.warp.x, trigger.warp.z)
  then
    return nil
  end
  return trigger
end

local function hasCoordinateAt(self, fieldX, fieldZ)
  local events = self.currentMap.fieldData.events and self.currentMap.fieldData.events.coordinates or {}
  for _, event in ipairs(events) do
    if
      fieldX >= event.x
      and fieldX < event.x + event.width
      and fieldZ >= event.z
      and fieldZ < event.z + event.height
    then
      return true
    end
  end
  return false
end

local function resolvePassiveSign(self)
  return self.eventResolver.resolvePassiveSign(self.currentMap, self.player)
end

-- The live warp identity a speculative approach would select, or nil when
-- the approach admits no warp into play. Input entries mirror the ordinary
-- input path; step entries additionally mirror the completed-step arrival
-- gates (no coordinate zone on the tile, no suppressed warp), so a
-- classified step warp is one the session would actually fire.
---@param entry "input"|"step" which trigger path to probe
---@param probeX integer stand tile x for input entries, destination tile x for step entries
---@param probeZ integer stand tile z for input entries, destination tile z for step entries
---@param facing string approach facing
---@return { mapId: integer?, fieldX: integer, fieldZ: integer, kind: string?, entry: string }? warp identity
function FieldSession:_navigationWarpProbe(entry, probeX, probeZ, facing)
  local map = self.currentMap
  if map == nil then
    return nil
  end
  local trigger = nil
  if entry == "input" then
    trigger = inputTriggerAt(self, probeX, probeZ, facing)
  else
    trigger = stepTriggerAt(self, probeX, probeZ, facing)
  end
  if trigger == nil or trigger.warp == nil then
    return nil
  end
  -- Eligibility mirrors the two production gates: the live facing-trigger
  -- path suppresses every warp but the directional ones, while the
  -- completed-step arrival path suppresses all of them.
  if entry == "input" then
    if
      trigger.kind ~= "directional"
      and WarpSystem.isSuppressed(self.transition.suppression, map.mapId, trigger.warp.x, trigger.warp.z)
    then
      return nil
    end
  else
    if WarpSystem.isSuppressed(self.transition.suppression, map.mapId, trigger.warp.x, trigger.warp.z) then
      return nil
    end
    if hasCoordinateAt(self, probeX, probeZ) then
      return nil
    end
  end
  return {
    mapId = map.mapId,
    fieldX = trigger.warp.x,
    fieldZ = trigger.warp.z,
    kind = trigger.kind,
    entry = entry,
  }
end

-- The camera copies its target synchronously, so all fixed-tick camera
-- samples share one session record. The allocating actorTarget stays for
-- callers that retain the result.
---@param self FieldSession
---@return { x: number, y: number, z: number }
local function cameraTargetInto(self)
  local target = self._tickScratch.cameraTarget
  -- A live script focus holds the camera; otherwise it follows the player.
  local focusId = self.actors:cameraTargetId()
  if focusId ~= nil then
    local position = self.actors:getPosition(focusId)
    if position ~= nil and type(position.worldY) == "number" then
      -- The focus carries its interpolated world triple while ordinary
      -- targets carry only the committed tile. A half pair is a malformed
      -- internal shape, never a projection.
      local hasWorldX = position.worldX ~= nil
      local hasWorldZ = position.worldZ ~= nil
      assert(hasWorldX == hasWorldZ, "camera target world coordinates must arrive as a pair")
      if hasWorldX and hasWorldZ then
        assert(
          type(position.worldX) == "number" and type(position.worldZ) == "number",
          "camera target world coordinates must be numbers"
        )
        target.x, target.y, target.z = position.worldX, position.worldY, position.worldZ
        return target
      end
      local world = FieldCoordinates.fieldToWorld(self.currentMap, position.fieldX, position.fieldZ, position.worldY)
      target.x, target.y, target.z = world.x, world.y, world.z
      return target
    end
  end
  target.x = self.player.worldX
  target.y = self.player.worldY
  target.z = self.player.worldZ
  return target
end

-- An event consumed on the arrival tile owns its tick: the tile settles
-- instead of interpolating onward. The fresh camera target samples first;
-- the shared pair settling owns the visual rest.
---@param self FieldSession
local function settleArrivalTile(self)
  self.camera:updateFixed(cameraTargetInto(self))
  settleHeldPairs(self)
end

-- The script client resolves the binding; an unbound coordinate event is a
-- composition fault.
---@param self FieldSession
---@param intent InteractionIntent
local function consumeCoordinateIntent(self, intent)
  local result = self.scriptClient:consume(intent, self.tick + 1)
  assert(
    result == ScriptInteractionClient.RESULTS.started or result == ScriptInteractionClient.RESULTS.blocked,
    "a coordinate event must be bound: " .. tostring(intent.mapId)
  )
  settleArrivalTile(self)
end

-- A passive sign facing the player settles the field the same way a
-- coordinate event does once the script client has consumed it.
---@param self FieldSession
---@param intent InteractionIntent
local function consumePassiveIntent(self, intent)
  self.scriptClient:consume(intent, self.tick + 1)
  settleArrivalTile(self)
end

---@alias FieldTickOutcome "continue"|"consumed"
local TICK_CONTINUES = "continue"
local TICK_CONSUMED = "consumed"

---@param self FieldSession
---@return FieldTickOutcome
local function finishTick(self)
  self:_advanceTick()
  return TICK_CONSUMED
end

-- Emits the standing tile's terrain overlay once the pending map entry
-- settles: a completed entry never steps, so without this the player
-- loads standing on tall grass instead of in it. Still-active entries
-- (blocked advances) and already-served entries are no-ops.
local function refreshEntryTerrain(self)
  if self._entryTerrainPending and not self.mapEntryController:isActive() then
    self._entryTerrainPending = false
    self:_emitTerrainResponse()
  end
end

---@param self FieldSession
---@return FieldTickOutcome
local function advancePreSchedulerBoundary(self)
  if self.mapEntryController:isActive() then
    if self.mapEntryController:advance(self.tick + 1) then
      return finishTick(self)
    end
    refreshEntryTerrain(self)
  elseif self.childResumePending and foregroundEnvironmentId(self.scriptScheduler) == nil then
    self.childResumePending = false
    -- The resume tick is consumed only when a map on_resume lifecycle
    -- actually starts: without one there is nothing to sequence, and the
    -- tick must reach normal arbitration so an edge pressed on the exact
    -- return-to-field tick (such as reopening the Start Menu) is not lost.
    if self.initController:hasLifecycle("on_resume") then
      assert(self.initController:startLifecycle("on_resume", self.tick + 1))
      return finishTick(self)
    end
  elseif
    self.initController
    and not self.initController.startLifecycle
    and self.initController:evaluate(self.tick + 1)
  then
    return finishTick(self)
  end
  return TICK_CONTINUES
end

---@param self FieldSession
---@return FieldTickOutcome
local function advancePostSchedulerBoundary(self)
  if self.mapEntryController:isActive() then
    if self.mapEntryController:advance(self.tick + 1) or self.mapEntryController:isActive() then
      return finishTick(self)
    end
    refreshEntryTerrain(self)
  end
  if self.mapEntryController:takeConnectionArrival() then
    local arrivalIntent = resolveCoordinate(self)
    if arrivalIntent then
      consumeCoordinateIntent(self, arrivalIntent)
      return finishTick(self)
    end
    local arrivalPassiveIntent = resolvePassiveSign(self)
    if arrivalPassiveIntent then
      consumePassiveIntent(self, arrivalPassiveIntent)
      return finishTick(self)
    end
  end
  return TICK_CONTINUES
end

-- A fresh ordinary step runs when B is held or the Start Menu lock holds it
-- for the player, the player owns the Running Shoes, and the avatar is in its
-- walking state (cycling and surfing keep their own pace).
---@param self FieldSession
---@param inputSnapshot table<string, unknown>
---@return boolean
local function shouldRun(self, inputSnapshot)
  local progression = self.progression
  if progression == nil or not progression:hasRunningShoes() then
    return false
  end
  if inputSnapshot.cancelDown ~= true and not progression:runningShoesLock() then
    return false
  end
  local avatar = self.playerAvatar
  return avatar == nil or avatar:durableState() == "walking"
end

---@class FieldSession.ModalStatus
---@field menu boolean
---@field contextChoice boolean
---@field yesNo boolean
---@field starterChoice boolean
---@field naming boolean
---@field party boolean
---@field mart boolean
---@field bank boolean the Mom bank amount screen owns the lane
---@field kurt boolean
---@field pc boolean
---@field pokegear boolean
---@field easyChat boolean script-owned word editor child
---@field safariCustomizer boolean script-owned area customizer child
---@field safariDecoration boolean script-owned decoration child
---@field voltorbFlip boolean script-owned card game child
---@field alphInscription boolean script-owned inscription child
---@field photoCapture boolean script-owned photographer capture child
---@field alphPuzzle boolean script-owned picture-puzzle child
---@field unownReport boolean script-owned Unown Report child
---@field care boolean script-owned care child (hatch/trade/reminder/Summary) owns the lane

-- One modal-status snapshot per tick edge: each host is probed exactly
-- once per snapshot, and the currently prohibited combinations fail here
-- instead of scattering per-lane checks across the tick. Menu and the
-- live choice route a tick's input without holding field-to-modal
-- capture; the context/script/party/mart/kurt/PC/Pokegear lanes hold it.
---@param self FieldSession
---@param status table<string, boolean> caller-owned record the snapshot overwrites
---@return FieldSession.ModalStatus
local function snapshotModalStatus(self, status)
  local yesNoHost = self.yesNoHost
  local starterChoice = self.starterChoice
  local partySelection = self.partySelection
  local martHost = self.martHost
  local bankHost = self.bankHost
  local kurtBoxHost = self.kurtBoxHost
  local monNaming = self.monNaming
  local careHost = self.pokemonCareApplications
  status.menu = self.menuHost:isModal()
  status.contextChoice = self.contextChoice:isActive()
  status.yesNo = yesNoHost ~= nil and yesNoHost:isModal()
  status.starterChoice = starterChoice ~= nil and starterChoice:isActive()
  status.naming = monNaming ~= nil and monNaming:isActive()
  status.party = partySelection ~= nil and partySelection:isActive()
  status.mart = martHost ~= nil and martHost:isActive()
  status.bank = bankHost ~= nil and bankHost:isActive()
  status.kurt = kurtBoxHost ~= nil and kurtBoxHost:isActive()
  status.pc = self.pcApplications:isActive()
  status.pokegear = self.pokegearApplications ~= nil and self.pokegearApplications:isActive() or false
  status.easyChat = self.easyChatScriptHost ~= nil and self.easyChatScriptHost:isActive() or false
  status.safariCustomizer = self.safariAreaCustomizerScriptHost ~= nil
      and self.safariAreaCustomizerScriptHost:isActive()
    or false
  status.safariDecoration = self.safariDecorationScriptHost ~= nil and self.safariDecorationScriptHost:isActive()
    or false
  status.voltorbFlip = self.voltorbFlipScriptHost ~= nil and self.voltorbFlipScriptHost:isActive() or false
  status.alphInscription = self.alphInscriptionHost ~= nil and self.alphInscriptionHost:isActive() or false
  status.photoCapture = self.photoCaptureHost ~= nil and self.photoCaptureHost:isActive() or false
  status.alphPuzzle = self.alphPuzzleHost ~= nil and self.alphPuzzleHost:isActive() or false
  status.unownReport = self.unownReportHost ~= nil and self.unownReportHost:isActive() or false
  status.care = careHost ~= nil and careHost:isActive() or false
  assert(
    not (status.yesNo and status.contextChoice),
    "field cannot present opcode-63 and contextual two-choice prompts at once"
  )
  assert(not (status.starterChoice and status.naming), "script-owned field modals are mutually exclusive")
  assert(
    not (status.mart and (status.starterChoice or status.naming or status.party or status.pc)),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (status.bank and (status.starterChoice or status.naming or status.party or status.pc or status.mart)),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (status.kurt and (status.starterChoice or status.naming or status.party or status.pc or status.mart)),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (status.pc and (status.starterChoice or status.naming or status.party)),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.pokegear
        and (status.starterChoice or status.naming or status.party or status.mart or status.kurt or status.pc)
      ),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.easyChat
        and (
          status.starterChoice
          or status.naming
          or status.party
          or status.mart
          or status.kurt
          or status.pc
          or status.pokegear
          or status.care
          or status.voltorbFlip
        )
      ),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.voltorbFlip
        and (
          status.starterChoice
          or status.naming
          or status.party
          or status.mart
          or status.bank
          or status.kurt
          or status.pc
          or status.pokegear
          or status.easyChat
          or status.safariCustomizer
          or status.safariDecoration
          or status.care
          or status.alphInscription
          or status.photoCapture
          or status.alphPuzzle
          or status.unownReport
        )
      ),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.safariCustomizer
        and (
          status.starterChoice
          or status.naming
          or status.party
          or status.mart
          or status.bank
          or status.kurt
          or status.pc
          or status.pokegear
          or status.easyChat
          or status.safariDecoration
          or status.care
          or status.voltorbFlip
          or status.alphInscription
          or status.photoCapture
          or status.alphPuzzle
          or status.unownReport
        )
      ),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.care
        and (
          status.starterChoice
          or status.naming
          or status.party
          or status.mart
          or status.bank
          or status.kurt
          or status.pc
          or status.pokegear
          or status.easyChat
          or status.safariCustomizer
          or status.safariDecoration
          or status.voltorbFlip
          or status.alphInscription
          or status.photoCapture
          or status.alphPuzzle
          or status.unownReport
        )
      ),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.safariDecoration
        and (
          status.starterChoice
          or status.naming
          or status.party
          or status.mart
          or status.bank
          or status.kurt
          or status.pc
          or status.pokegear
          or status.easyChat
          or status.safariCustomizer
          or status.care
          or status.voltorbFlip
          or status.alphInscription
          or status.photoCapture
          or status.alphPuzzle
          or status.unownReport
        )
      ),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.alphInscription
        and (
          status.voltorbFlip
          or status.starterChoice
          or status.naming
          or status.party
          or status.mart
          or status.bank
          or status.kurt
          or status.pc
          or status.pokegear
          or status.easyChat
          or status.safariCustomizer
          or status.safariDecoration
          or status.care
          or status.alphPuzzle
          or status.unownReport
        )
      ),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.alphPuzzle
        and (
          status.starterChoice
          or status.naming
          or status.party
          or status.mart
          or status.bank
          or status.kurt
          or status.pc
          or status.pokegear
          or status.easyChat
          or status.safariCustomizer
          or status.safariDecoration
          or status.care
          or status.alphInscription
          or status.photoCapture
          or status.unownReport
        )
      ),
    "script-owned field modals are mutually exclusive"
  )
  assert(
    not (
        status.unownReport
        and (
          status.starterChoice
          or status.naming
          or status.party
          or status.mart
          or status.bank
          or status.kurt
          or status.pc
          or status.pokegear
          or status.easyChat
          or status.safariCustomizer
          or status.safariDecoration
          or status.care
          or status.alphInscription
          or status.photoCapture
          or status.alphPuzzle
        )
      ),
    "script-owned field modals are mutually exclusive"
  )
  return status --[[@as FieldSession.ModalStatus]]
end

-- The capture-holding lane behind a snapshot, or nil on the raw field
-- lane. At most one capture lane can be active (see snapshotModalStatus).
---@param status FieldSession.ModalStatus
---@return string? capture-holding lane name
local function captureOwner(status)
  if status.contextChoice then
    return "context"
  end
  if status.starterChoice or status.naming then
    return "script"
  end
  if status.party then
    return "party"
  end
  if status.mart then
    return "mart"
  end
  if status.bank then
    return "bank"
  end
  if status.pc then
    return "pc"
  end
  if status.kurt then
    return "kurt"
  end
  if status.pokegear then
    return "pokegear"
  end
  if status.easyChat then
    return "easyChat"
  end
  if status.safariCustomizer then
    return "safariCustomizer"
  end
  if status.safariDecoration then
    return "safariDecoration"
  end
  if status.voltorbFlip then
    return "voltorbFlip"
  end
  if status.alphInscription then
    return "alphInscription"
  end
  if status.photoCapture then
    return "photoCapture"
  end
  if status.alphPuzzle then
    return "alphPuzzle"
  end
  if status.unownReport then
    return "unownReport"
  end
  if status.care then
    return "care"
  end
  return nil
end

---@param self FieldSession
---@param inputSnapshot table<string, unknown>
---@return boolean playerInputOwnedAtTickStart
---@return boolean modalInputOwnedAtTickStart
local function runScriptPhase(self, inputSnapshot)
  local playerInputOwnedAtTickStart = playerInputOwned(self.scriptScheduler)
  local schedulerInput = self._tickScratch.schedulerInput
  schedulerInput.heldDirection = inputSnapshot.heldDirection
  schedulerInput.pressedDirection = inputSnapshot.pressedDirection
  schedulerInput.pressedAction = inputSnapshot.actionPressed
  schedulerInput.pressedCancel = inputSnapshot.cancelPressed
  -- Held button facts travel with the edges: the script dialogue host needs
  -- them to time the text-speed hold cadence on its script-owned boxes.
  schedulerInput.actionDown = inputSnapshot.actionDown
  schedulerInput.cancelDown = inputSnapshot.cancelDown
  -- The source START key: menu hosts translate it into their own events, and
  -- a source surface that owns the field directly (the League ending's credit
  -- roll) reads the raw edge here.
  schedulerInput.menuPressed = inputSnapshot.menuPressed
  schedulerInput.menuEvents = nil
  schedulerInput.uiEvents = nil
  -- The script-owned starter modal routes the same normalized UI events to
  -- the scheduler while it owns the choice; like the contextual choice it
  -- suppresses the raw field edges for that tick. The script-owned party
  -- modal and companion application ride the same lane: one shared snapshot
  -- reaches the scheduler and the session never steps either controller.
  local before = snapshotModalStatus(self, self._modalBefore)
  local kurtBoxModal = before.kurt
  local modalInputOwnedAtTickStart = before.menu
    or before.contextChoice
    or before.yesNo
    or before.starterChoice
    or before.party
    or before.mart
    or before.bank
    or kurtBoxModal
    or before.pc
    or before.naming
    or before.pokegear
    or before.easyChat
    or before.safariCustomizer
    or before.safariDecoration
    or before.voltorbFlip
    or before.alphInscription
    or before.photoCapture
    or before.alphPuzzle
    or before.unownReport
    or before.care
    or self.dialogue:isModal()
    or self.signpost:isModal()
    or self.applicationHost:isActive()
  -- A borrowed gesture is valid only while its choice stays open: every
  -- tick without an active contextual choice drops stale capture so a
  -- release from an old choice cannot answer a later one. This runs even
  -- on fully idle ticks, covering the close tick's successor.
  if not before.contextChoice and self.yesNoHost ~= nil then
    self.yesNoHost:clearBorrowedChoice()
  end
  if
    before.menu
    or before.contextChoice
    or before.starterChoice
    or before.naming
    or before.party
    or before.mart
    or before.bank
    or before.kurt
    or before.pc
    or before.yesNo
    or before.pokegear
    or before.easyChat
    or before.safariCustomizer
    or before.safariDecoration
    or before.voltorbFlip
    or before.alphInscription
    or before.photoCapture
    or before.alphPuzzle
    or before.unownReport
    or before.care
  then
    local uiEvents = nil
    local easyChatHost = self.easyChatScriptHost
    local voltorbFlipHost = self.voltorbFlipScriptHost
    if before.voltorbFlip and voltorbFlipHost ~= nil then
      uiEvents = self.input:uiSnapshot(self.tick + 1, voltorbFlipHost:activeUiInput())
    elseif before.easyChat and easyChatHost ~= nil then
      uiEvents = self.input:uiSnapshot(self.tick + 1, easyChatHost:activeUiInput())
    elseif before.safariCustomizer and self.safariAreaCustomizerScriptHost ~= nil then
      uiEvents = self.input:uiSnapshot(self.tick + 1, self.safariAreaCustomizerScriptHost:activeUiInput())
    elseif before.safariDecoration and self.safariDecorationScriptHost ~= nil then
      uiEvents = self.input:uiSnapshot(self.tick + 1, self.safariDecorationScriptHost:activeUiInput())
    elseif before.alphInscription and self.alphInscriptionHost ~= nil then
      uiEvents = self.input:uiSnapshot(self.tick + 1, self.alphInscriptionHost:activeUiInput())
    elseif before.photoCapture then
      uiEvents = {}
    elseif before.alphPuzzle and self.alphPuzzleHost ~= nil then
      uiEvents = self.input:uiSnapshot(self.tick + 1, self.alphPuzzleHost:activeUiInput())
    elseif before.unownReport and self.unownReportHost ~= nil then
      uiEvents = self.input:uiSnapshot(self.tick + 1, self.unownReportHost:activeUiInput())
    elseif before.bank then
      uiEvents = self.input:uiSnapshot(self.tick + 1, { buttons = { start = true } })
    else
      uiEvents = self.input:uiSnapshot(self.tick + 1)
    end
    if before.menu then
      schedulerInput.menuEvents = self.menuHost:inputEvents(uiEvents)
    elseif before.yesNo then
      schedulerInput.uiEvents = assert(self.yesNoHost, "active choice requires its host"):inputEvents(uiEvents)
    elseif before.contextChoice then
      local present =
        assert(self.contextChoicePresentation, "field session contextChoicePresentation callback required")
      -- A nil record means the choice is open but unpresentable (no screen
      -- topology): draw shows nothing and the tick keeps the pre-existing
      -- raw lane so keyboard/controller answers still work.
      local status = present()
      if status == nil then
        schedulerInput.uiEvents = uiEvents
      else
        schedulerInput.uiEvents =
          assert(self.yesNoHost, "active contextual choice requires its host"):inputEventsFor(status, uiEvents)
      end
    else
      schedulerInput.uiEvents = uiEvents
    end
    -- The care application keeps its raw scheduler edges: hatch, trade and
    -- reminder scenes read pressedDirection/Action/Cancel directly, while
    -- the Summary adapter also forwards the ordered uiEvents batch (which
    -- carries the pointer queue). Every other modal suppresses the raw
    -- field edges for its tick so they cannot leak through to the field.
    local careOnly = before.care
      and not (
        before.menu
        or before.contextChoice
        or before.starterChoice
        or before.naming
        or before.party
        or before.mart
        or before.bank
        or before.kurt
        or before.pc
        or before.yesNo
        or before.pokegear
        or before.easyChat
        or before.safariCustomizer
        or before.safariDecoration
        or before.voltorbFlip
        or before.alphInscription
        or before.photoCapture
        or before.alphPuzzle
        or before.unownReport
      )
    if not careOnly then
      schedulerInput.pressedDirection = nil
      schedulerInput.pressedAction = nil
      schedulerInput.pressedCancel = nil
    end
  end
  self.scriptScheduler:step(self.tick + 1, schedulerInput)
  self.menuHost:advance(self.tick + 1)
  -- One capture transition per tick edge from the before/after ownership
  -- sets: entering a capture lane begins once, leaving one clears once,
  -- and one capture owner replacing another inside the same scheduler
  -- step keeps capture held with no toggle.
  local after = snapshotModalStatus(self, self._modalAfter)
  local beforeOwner = captureOwner(before)
  local afterOwner = captureOwner(after)
  if beforeOwner ~= afterOwner then
    if beforeOwner == nil then
      self.input:beginUi(self.tick + 1)
    elseif afterOwner == nil then
      self.input:clearUi()
    end
  end
  return playerInputOwnedAtTickStart, modalInputOwnedAtTickStart
end

function FieldSession:updateFixed(inputSnapshot)
  -- Ordinary field-audio policy runs for same-zone completed steps. Map-entry
  -- and changed-zone audio are owned by FieldAudioController:enterMap and
  -- FieldAudioController:enterZone respectively.
  inputSnapshot = inputSnapshot or self.input:snapshot()
  -- Per-tick auto-drive marker: set when a merged navigation intent rides
  -- the ordinary tail below, consumed at the carry assignment. Early owner
  -- returns leave it for the next tick's reset, never for a stale carry.
  self._navigationDroveTick = false
  -- A field event holding this tick resets an ambient ring before any
  -- owner branch below returns early, like the source reset when an event
  -- starts. The open Start Menu keeps the ring and its tone running; its
  -- destinations apply their own reset.
  if self.incomingCalls ~= nil then
    if self.applicationHost:isActive() then
      if self.applicationHost:phase() == "menu" then
        offerPhoneOpportunity(self, false, false)
      end
    elseif self:_phoneClaimed() then
      offerPhoneOpportunity(self, true, false)
    end
  end
  -- A buffered menu edge survives only ordinary ticks: a transition,
  -- entry, battle, foreground hold, or modal owner claiming this tick
  -- discards it before any branch below can consume it.
  if self._pendingMenuRequest ~= nil then
    local transition = self.transition
    local entry = self.mapEntryController
    local host = self.applicationHost
    local dialogue = self.dialogue
    local kurtBoxHost = self.kurtBoxHost
    local ownerClaimed = self.battleActive == true
      or self.foregroundHold == true
      or self.fieldCallHandle ~= nil
      or (transition ~= nil and (transition.locked == true or transition.completed ~= nil))
      or (entry ~= nil and type(entry.isActive) == "function" and entry:isActive())
      or (host ~= nil and type(host.isActive) == "function" and host:isActive())
      or (dialogue ~= nil and type(dialogue.isModal) == "function" and dialogue:isModal())
      or (kurtBoxHost ~= nil and type(kurtBoxHost.isBrowseActive) == "function" and kurtBoxHost:isBrowseActive())
    if ownerClaimed then
      self._pendingMenuRequest = nil
    end
  end
  if self.overworld ~= nil then
    self.overworld:updateFixed()
  end
  -- The avatar presentation phase advances once per fixed tick before any
  -- modal branch can return, so the surf bob runs on the field cadence even
  -- while ordinary world simulation is frozen.
  if self.playerAvatar then
    self.playerAvatar:updateFixed()
  end
  local carriedBoundaryDirection = self._boundaryMovementDirection
  self._boundaryMovementDirection = nil
  if self.terrainEffects then
    -- The effect clock advances with every live owner: the player and every
    -- object on the current actor map. Each effect remembers the object that
    -- stepped into it, so held grass releases on that object's own
    -- displacement instead of on the player's.
    self.terrainEffects:updateFixed(self:_collectTerrainOwners())
  end
  -- The door/stair choreography drives the player during the locked
  -- transition: the pose clock hears the locomotion state at tick start, the
  -- camera tracks the continuous XYZ, and the scene's animated props
  -- advance under the choreographed locked tick. The camera samples on
  -- every locked tick and on the completion tick -- never coupled to
  -- player motion -- so interpolation pairs collapse instead of replaying.
  local locomotionAtTickStart = self.player:presentationStateInto(self._tickScratch.playerPresentation).locomotionActive
  local previewWasHidden = self.transition.phase == FieldTransition.PHASES.preview
    and not self.mapEntryController:destinationWorldPresentable()
  local transitionInput = inputSnapshot
  if previewWasHidden then
    transitionInput = nil -- the map-entry script, not the preview, owns A
  end
  local playerAdvanced = self.transition:updateFixed(transitionInput)
  if self.fieldCallHandle ~= nil and self.transition.phase ~= FieldTransition.PHASES.idle then
    self:_cancelFieldCall("field-transition-started")
  end
  if self.transition.locked or self.transition.completed then
    -- Every owner-claimed tick below retires tap navigation: a route never
    -- survives a modal, transition, script, or battle owner, and never
    -- resumes after one. Manual physical input cancels at admission; these
    -- branches return before admission runs.
    self:cancelNavigation()
    if not playerAdvanced and self.player.motion == "idle" then
      self.player:collapseRenderInterpolation()
    end
    self.currentMap:updateAnimated()
    -- The ladder avatar keeps its climb loop running through the locked
    -- transition even on ticks where the player reports no step completion.
    local ladderActive = self.playerAvatar ~= nil and self.playerAvatar:visualState() == "ladder"
    if (playerAdvanced or ladderActive) and self.playerVisual then
      self.playerVisual:updateFixed(locomotionAtTickStart)
    end
    self.camera:updateFixed(cameraTargetInto(self))
    if self.transition.completed then
      collapseCameraInterpolation(self.camera)
    end
    -- Keep the just-arrived tile stable until the application consumes the
    -- completion event and autosaves it, even when movement remains held.
    if self.transition.completed and self.input.clearEdges then
      self.input:clearEdges()
    end
    if
      self.transition.phase == FieldTransition.PHASES.preview
      and self.mapEntryController:isActive()
      and not self.mapEntryController:destinationWorldPresentable()
    then
      if advancePreSchedulerBoundary(self) == TICK_CONSUMED then
        return
      end
      self.actors:beginFixedStep()
      runScriptPhase(self, inputSnapshot)
      if advancePostSchedulerBoundary(self) == TICK_CONSUMED then
        return
      end
    end
    self:_advanceTick()
    return
  end

  local callHandle = self.fieldCallHandle
  if callHandle ~= nil then
    self:cancelNavigation()
    local host = assert(self.pokegearApplications, "an owned field call keeps its composed host")
    local activeHostHandle = host:activeHandle()
    if activeHostHandle ~= nil and activeHostHandle ~= callHandle then
      self.fieldCallHandle = nil
      self.input:clearUi()
    else
      if activeHostHandle == callHandle then
        host:step(callHandle, self.input:uiSnapshot(self.tick + 1))
      end
      if host:result(callHandle) ~= nil then
        host:close(callHandle)
        self.fieldCallHandle = nil
        self.input:clearUi()
      end
    end
    self:_advanceTick()
    return
  end

  local kurtBoxHost = self.kurtBoxHost
  if kurtBoxHost ~= nil and kurtBoxHost:isBrowseActive() then
    self:cancelNavigation()
    assert(
      not self.applicationHost:isActive()
        and not self.menuHost:isModal()
        and not self.dialogue:isModal()
        and not self.signpost:isModal()
        and not self.contextChoice:isActive()
        and not (self.yesNoHost ~= nil and self.yesNoHost:isModal())
        and not (self.starterChoice ~= nil and self.starterChoice:isActive())
        and not (self.partySelection ~= nil and self.partySelection:isActive())
        and not (self.martHost ~= nil and self.martHost:isActive())
        and not (self.bankHost ~= nil and self.bankHost:isActive())
        and not self.pcApplications:isActive()
        and not (self.monNaming ~= nil and self.monNaming:isActive())
        and not isForegroundActive(self.scriptScheduler),
      "registered Apricorn Box owns the exclusive field modal lane"
    )
    local handle = assert(kurtBoxHost:activeHandle(), "active Apricorn Box publishes its handle")
    kurtBoxHost:stepBrowse(handle, self.input:uiSnapshot(self.tick + 1))
    if not kurtBoxHost:isBrowseActive() then
      self.input:clearUi()
    end
    self:_advanceTick()
    return
  end

  -- Application ownership: while the application host is active (Start Menu
  -- or a child application, in any of its phases) it is the one modal owner
  -- -- the session steps only it, once per fixed tick, and freezes world
  -- simulation (no player/actors/scheduler/interaction/movement). Opening a
  -- second incompatible modal is a programming invariant, asserted here.
  if self.applicationHost:isActive() then
    self:cancelNavigation()
    assert(
      not self.dialogue:isModal() and not self.signpost:isModal() and not self.menuHost:isModal(),
      "the application host owns the tick; no other modal may be active"
    )
    local uiEvents = self.input:uiSnapshot(self.tick + 1, self.applicationHost:activeUiInput())
    -- While the Start Menu is active, the menu button has the same close
    -- semantics as HGSS X: a fresh menu edge becomes the controller's menu
    -- event. A child application's own input policy applies instead.
    if inputSnapshot.menuPressed then
      uiEvents[#uiEvents + 1] = { type = "menu" }
    end
    local wasApplication = self.applicationHost:phase() == "application"
    self.applicationHost:updateFixed(uiEvents)
    local afterPhase = self.applicationHost:phase()
    -- A completed child returns to a refreshed menu or to the field on the
    -- same tick; either successful return resumes field obligations, while
    -- the terminal failure state queues nothing.
    if wasApplication and (afterPhase == "menu" or afterPhase == "closed") then
      self:onChildApplicationResume()
    end
    self:_advanceTick()
    return
  end

  -- Modal ownership: while a dialogue is open the world steps freeze -- no
  -- queued visibility changes, no facing-warp check, no movement, no warp
  -- commit, no pose clocks, no camera motion. Only the dialogue reads this
  -- tick's input, and the scene animation clock keeps advancing: HGSS's
  -- field update path does not couple map-prop animation progression to
  -- dialogue ownership, so wind/machines keep running while a message box
  -- is up.
  -- Script-owned boxes are exempt while their foreground owner lives: the
  -- script scheduler steps them from its own async phase and the script
  -- phase owns the tick instead. An orphaned script-owned box (no
  -- foreground owner) returns to field ownership so a final close press
  -- can still dismiss it instead of stranding the field modal.
  local scriptOwned = self.dialogue.isScriptOwned and self.dialogue:isScriptOwned()
  if self.dialogue:isModal() and (not scriptOwned or not isForegroundActive(self.scriptScheduler)) then
    self:cancelNavigation()
    self.currentMap:updateAnimated()
    self.dialogue:step(inputSnapshot)
    self:_advanceTick()
    return
  end

  -- Field animation clock: the world's animated props advance once per tick
  -- -- ordinary movement, script-locked ticks, interaction ticks, the
  -- transition-start tick, and modal-dialogue ticks alike (transition ticks
  -- advance it in the branch above). FieldSession owns this clock; the map
  -- aggregate fans one call out to the central scene runtime and the
  -- neighbor coverage runtime. No other module steps it.
  self.currentMap:updateAnimated()

  if advancePreSchedulerBoundary(self) == TICK_CONSUMED then
    return
  end

  self.actors:beginFixedStep()
  -- Like the actors' step begin: a still player's render pair settles before
  -- this tick can move it, so a scripted step keeps its arrival tick's pair
  -- and a tick that moves nothing renders in place.
  if self.player.motion == "idle" and type(self.player.collapseRenderInterpolation) == "function" then
    self.player:collapseRenderInterpolation()
  end
  -- The pose clock treats a tick as locomoting when the player was locomoting
  -- at either end of it, so a scripted walk's gait phase carries across its
  -- commit tick instead of restarting on every arrival. Capture the state
  -- before the scheduler advances scripted motion; the visual reads the
  -- post-tick snapshot itself and takes this as the tick-start half.
  local scriptedLocomotionAtTickStart =
    self.player:presentationStateInto(self._tickScratch.playerPresentation).locomotionActive
  local playerInputOwnedAtTickStart, modalInputOwnedAtTickStart = runScriptPhase(self, inputSnapshot)
  -- A scripted walk commits during the script phase, before the ordinary
  -- update: publish its step before any higher-priority owner can claim the
  -- tick and return early.
  self:_emitCommittedPlayerSteps()
  if advancePostSchedulerBoundary(self) == TICK_CONSUMED then
    return
  end

  if self:_gameplaySuspended() then
    self:cancelNavigation()
    if self.audio then
      self.audio:updateField()
    end
    self:_advanceTick()
    return
  end

  local playerInputOwnedAfterScheduler = isPlayerInputOwned(self.scriptScheduler)
  local foregroundActive = isForegroundActive(self.scriptScheduler)
  local inputSuppressedThisTick = playerInputOwnedAtTickStart
    or playerInputOwnedAfterScheduler
    or self.battleActive
    or modalInputOwnedAtTickStart
  -- Start Menu arbitration: a pending script reopen request (opcode 61's
  -- startMenuReopen service) opens the menu at this point, then the menu
  -- edge is gated by the idle-boundary check (checked after the single
  -- script-scheduler step established the field lock state, before actor
  -- stepping, interaction resolution, warps, or player movement). The host's
  -- boolean answers "did the open consume this tick?": true for a successful
  -- open and for a fatal composition failure (the host has entered its
  -- terminal failed state, which must freeze the rest of this tick); false
  -- means the menu is unavailable and the field continues stepping normally.
  -- This arbitration freezes world presentation (actors, player, camera) on
  -- its tick, so it runs before the actor step. The source samples the menu
  -- edge only on a settled avatar (FieldInput_Update, field_control.c:121-171,
  -- admits PLAYER_MOVE_STATE_END/NONE), so an edge read while the player's own
  -- step or turn is in flight dies with its tick: canOpenStartMenu rejects it
  -- and nothing is retained for the settle tick. The player presses again once
  -- settled.
  if self.player.motion == "idle" and self.applicationHost:takeReopen(self.tick + 1) then
    self:cancelNavigation()
    self:_advanceTick()
    return
  end
  -- A pending child resume owns the tick before any new claim: it is an
  -- already-active owner, not a fresh edge.
  if self.childResumePending then
    self:cancelNavigation()
    self:_advanceTick()
    return
  end
  -- Retail ordinary-input order (field_control.c FieldInput_Process):
  -- on-frame map scripts, then trainer sight, each consuming the tick on
  -- success, before ordinary movement/input work. Both run after the
  -- active-owner gates above and the settled idle boundary, and before
  -- fresh lower-priority edges (registered item, Start menu, incoming
  -- phone call) so a trainer standing in a sight ray cannot be postponed
  -- by opening the menu on the same tick. World presentation has not
  -- stepped yet, so a successful claim freezes actors/player/camera. The
  -- arrival frame checks sight again after the committed move (see the
  -- completed-step boundary below), matching PlayerAvatar_UpdateMovement
  -- running before FieldInput_Process in FieldSystem_Control.
  if self.initController and self.initController.startLifecycle then
    local evaluateFrame = self.initController.evaluateFrame
    -- On-frame map scripts start only on a settled player boundary. A script
    -- that took the field mid-step would freeze the unfinished step (its
    -- follower trail included) and could then never move a player that is
    -- still physically walking. The next step boundary always offers the rule
    -- again, because the committed tile ends its tick with an idle motion.
    if evaluateFrame and self.player.motion == "idle" and evaluateFrame(self.initController, self.tick + 1) then
      self:_advanceTick()
      return
    end
  end
  -- Retail sight admission, immediately after a refused on-frame script and
  -- before lower-priority fresh input. A successful claim consumes the tick
  -- so the same edge cannot also start movement. The claim itself owns the
  -- modal/field-ready gates through admitsTrainerSight plus the
  -- coordinator's script/battle guards; a held tick keeps its
  -- higher-priority owner. Thrown invariant failures propagate: a missing
  -- trainer encounter must never masquerade as a refused sighting. A player
  -- with a step or jump in flight is not claimed here: the script lock would
  -- freeze that motion mid-tile while locomotion stays active and the
  -- trainer approach waits for it to end, stranding the engagement (the
  -- rider crossing a ray at speed hits this every tile). The
  -- completed-step claim below owns the arrival tile instead, once the
  -- motion has settled idle on it.
  if
    not inputSuppressedThisTick
    and self._trainerSightClaim ~= nil
    and self.player.motion ~= "walking"
    and self.player.motion ~= "jumping"
  then
    if self._trainerSightClaim() == true then
      self:cancelNavigation()
      self:_advanceTick()
      return
    end
  end
  if
    inputSnapshot.registeredSlotPressed
    and kurtBoxHost ~= nil
    and not inputSuppressedThisTick
    and canOpenStartMenu(self)
    and kurtBoxHost:openRegisteredBrowse(inputSnapshot.registeredSlotPressed)
  then
    self:cancelNavigation()
    self.input:beginUi(self.tick + 1)
    self:_advanceTick()
    return
  end
  if
    inputSnapshot.registeredSlotPressed
    and self.registeredItemUse ~= nil
    and not inputSuppressedThisTick
    and canOpenStartMenu(self)
    and self.registeredItemUse(inputSnapshot.registeredSlotPressed)
  then
    self:cancelNavigation()
    self:_advanceTick()
    return
  end
  -- A closed-HUD menu tap that lands mid-step waits for the first safe
  -- idle boundary instead of dying with its tick: buffer one edge while
  -- the field is otherwise eligible but the avatar is still settling. The
  -- buffer dies on any ineligible tick or fresh manual direction, and it
  -- never fires while a direction is held: continued manual movement wins
  -- over the stale tap. It never re-fires after opening.
  local menuEdge = inputSnapshot.menuPressed == true
  local menuOtherwiseEligible = not inputSuppressedThisTick
    and self.transition.phase == FieldTransition.PHASES.idle
    and self:isRoamingFree()
    and not self.player:isForcedMoving()
  if menuEdge and menuOtherwiseEligible and self.player.motion ~= "idle" then
    self._pendingMenuRequest = { feedbackSource = inputSnapshot.menuPressedFeedbackSource }
  elseif inputSnapshot.pressedDirection ~= nil or not menuOtherwiseEligible then
    self._pendingMenuRequest = nil
  end
  local bufferedMenuRequest = self._pendingMenuRequest
  local bufferedMenu = bufferedMenuRequest ~= nil
    and inputSnapshot.pressedDirection == nil
    and inputSnapshot.heldDirection == nil
  if (menuEdge or bufferedMenu) and canOpenStartMenu(self) then
    local admittedMenuRequest = bufferedMenuRequest
    if menuEdge then
      admittedMenuRequest = { feedbackSource = inputSnapshot.menuPressedFeedbackSource }
    end
    self._pendingMenuRequest = nil
    if self.applicationHost:requestOpen(self.tick + 1) then
      self:_acknowledgeMenu(admittedMenuRequest and admittedMenuRequest.feedbackSource)
      self:cancelNavigation()
      self:_advanceTick()
      return
    end
  end

  if
    inputSnapshot.actionPressed
    and playerStationary(self)
    and self.incomingCalls ~= nil
    and not inputSuppressedThisTick
    and not inputSnapshot.menuPressed
    and inputSnapshot.registeredSlotPressed == nil
    and self.transition.phase == FieldTransition.PHASES.idle
    and not self:_phoneClaimed()
    and self.incomingCalls:notification() ~= false
  then
    assert(self.pokegearApplications, "incoming calls require the composed companion host")
    self.fieldCallHandle = self.incomingCalls:accept("field:incoming")
    assert(
      self.pokegearApplications:activeHandle() == self.fieldCallHandle,
      "accepted incoming call handle belongs to the composed companion host"
    )
    self.input:beginUi(self.tick + 1)
    self:cancelNavigation()
    self:_advanceTick()
    return
  end

  -- World presentation advances even while a foreground script runs, and
  -- exactly once per world-advancing tick (not once per same-run presence
  -- flush). Input suppression does not freeze it.
  local playerFacts = self._tickScratch.playerFacts
  playerFacts.fieldX = self.player.fieldX
  playerFacts.fieldZ = self.player.fieldZ
  playerFacts.surfaceId = self.player.surfaceId
  playerFacts.worldY = self.player.worldY
  local actorContext = self._tickScratch.actorContext
  actorContext.autonomousLocked = self.scriptScheduler:autonomousActorsLocked()
  actorContext.playerCandidates = self.player:collisionCandidatesInto(self._tickScratch.collisionCandidates)
  self.actors:step(self.tick + 1, actorContext)
  self:emitCommittedActorSteps()

  if inputSuppressedThisTick then
    self:cancelNavigation()
    -- A held tick belongs to its higher-priority owner: an ambient ring
    -- resets here while its pending trigger survives for a later evaluation.
    offerPhoneOpportunity(self, true, false)
    -- Session-owned traversal still progresses while manual input stays
    -- frozen: field-move hops begin with "tick" advancement precisely so
    -- the fixed field update (not the script task) advances them, and the
    -- suppressed tick is that update while a menu script holds the lock.
    -- Without this the hop never settles: the mount stages, then the
    -- player walks in place on the shore forever.
    self.player:advanceTickMotion()
    self.player:playOutWallBump()
    collapseCameraInterpolation(self.camera)
    if self.playerVisual then
      local suppressedPresentation = self.player:presentationStateInto(self._tickScratch.playerPresentation)
      self.playerVisual:updateFixed(scriptedLocomotionAtTickStart, suppressedPresentation.ordinaryStepSpeed)
    end
    self.camera:updateFixed(cameraTargetInto(self))
    self:_advanceTick()
    return
  end

  -- Active foreground blocks acquiring another foreground owner even without
  -- an explicit player lock, but does not suppress player movement when
  -- input is not locked.

  if self.transition.suppression then
    self.transition.suppression = WarpSystem.updateSuppression(
      self.transition.suppression,
      self.currentMap.mapId,
      self.player.fieldX,
      self.player.fieldZ
    )
  end

  -- Tap navigation rides the ordinary tail as the lowest-priority admitted
  -- input, merged here before the facing-trigger, Action, and movement
  -- branches so auto edges flow through the exact production gates manual
  -- edges use. At most one controller edge per tick; the physical snapshot
  -- is never mutated and no auto edge reaches scheduler/modal arbitration.
  local effectiveSnapshot = self:_admitNavigationIntent(inputSnapshot, foregroundActive, inputSuppressedThisTick)
  if not foregroundActive then
    -- Facing-trigger path: an idle player pressing a direction
    -- evaluates the HGSS input path -- a blocked DOOR tile ahead, or a
    -- direction-gated standing door/stairs/warp on the player's own tile.
    -- A valid movement-driven traversal/warp candidate outranks a passive
    -- directional sign eligible on the same tick, so this check runs first;
    -- the passive sign below is only reached when no valid traversal exists.
    -- An input-path warp trigger outranks the inferred zone seam: the
    -- trigger path never steps, so the boundary can never complete a
    -- crossing for the press. Without a trigger the press falls through to
    -- ordinary movement, where the boundary commits its own zone crossing
    -- once the step completes.
    local direction = effectiveSnapshot.pressedDirection or effectiveSnapshot.heldDirection
    if playerStationary(self) and direction then
      -- A coordinate event on the tile being entered owns the step, even when
      -- that tile is also a direction-triggered warp. The ROM evaluates the
      -- arrival event after the step; pre-empting it here would leave the
      -- generated coordinate script unresolved.
      local trigger = self:_navigationInputTrigger(direction)
      if trigger then
        self.player.facing = direction
        self.transition:start(self.currentMap, trigger, direction)
        self:_advanceTick()
        return
      end
    end

    -- An idle player's Action edge resolves an interaction
    -- before movement or warps are evaluated. A consumed interaction owns the
    -- tick (the dialogue becomes modal on it), so the same edge cannot also
    -- start a move or warp. The edge itself was already consumed by the input
    -- snapshot, so a held Action cannot re-open anything. Action-button
    -- interactions retain their explicit-button semantics regardless of
    -- traversal precedence -- they are only eligible when the action button
    -- itself is the initiating input.
    if playerStationary(self) and effectiveSnapshot.actionPressed then
      local interactionSnapshot = self._tickScratch.interactionSnapshot
      interactionSnapshot.runtimeMap = self.currentMap
      interactionSnapshot.fieldX = self.player.fieldX
      interactionSnapshot.fieldZ = self.player.fieldZ
      interactionSnapshot.surfaceId = self.player.surfaceId
      interactionSnapshot.worldY = self.player.worldY
      interactionSnapshot.facing = self.player.facing
      interactionSnapshot.surfing, interactionSnapshot.surfAllowed, interactionSnapshot.onBridge = surfFlags(self)
      interactionSnapshot.safari = self.safariInteractionFacts ~= nil and self.safariInteractionFacts() or nil
      interactionSnapshot.tick = self.tick + 1
      local intent = self.interactions:resolve(interactionSnapshot)
      if intent and intent.kind == "object" then
        -- FieldInput_Process: talking to an object stops the avatar first.
        self.player:stopAndFace()
      end
      if intent then
        -- The script client resolves the binding, starts the composed script,
        -- and runs it during this tick. There is no fallback client: the
        -- binding audit at load time guarantees every interactable event is
        -- bound, so an unmapped intent here is a composition fault, not a
        -- silent absorption. An intent whose raw script id addresses a global
        -- standard script the composition does not carry has nothing to run
        -- and claims nothing.
        local result = self.scriptClient:consume(intent, self.tick + 1)
        local results = ScriptInteractionClient.RESULTS
        if result == results.unavailable then
          -- The intent addresses a global standard script this composition
          -- does not carry yet: there is no runnable script to start, so the
          -- press claims nothing and the tick runs on.
        else
          assert(
            result == results.started or result == results.blocked,
            "an interactable event must be bound: " .. tostring(intent.mapId)
          )
          self:_advanceTick()
          return
        end
      end
    end

    -- A coordinate event on the tile the passive sign also faces is a
    -- movement-driven traversal candidate that only resolves once the player
    -- actually steps onto that tile (the completed-step branch below). Firing
    -- the passive sign here, before the step, would hijack the field ahead of
    -- that traversal ever being attempted, so the passive sign yields to a
    -- pending coordinate on the same tile and lets the step proceed normally.
    local passiveDirection = effectiveSnapshot.pressedDirection or effectiveSnapshot.heldDirection
    if
      playerStationary(self)
      and passiveDirection == self.player.facing
      and not hasCoordinateAhead(self, passiveDirection)
      -- A tap-to-walk leg never stops to read en route: the passive sign
      -- only fires for hand-steered input. Tapping the sign itself still
      -- reads it through the Action branch below.
      and (self._navigation == nil or not self._navigation:isActive())
    then
      local intent = resolvePassiveSign(self)
      if intent then
        self.scriptClient:consume(intent, self.tick + 1)
        self:_advanceTick()
        return
      end
    end
  end

  -- The pose clock treats a tick as locomoting if the player was locomoting at either
  -- end of it, so the gait phase carries across the tile commit instead of
  -- restarting on every arrival (the ROM's walk range spans two tiles). The
  -- pre-scheduler capture is the true tick-start half: a script phase that
  -- commits its scripted action must not make the arrival tick look idle.
  local ordinaryPresentation = self.player:presentationStateInto(self._tickScratch.playerPresentation)
  local ordinaryStepSpeedAtTickStart = ordinaryPresentation.ordinaryStepSpeed

  local movementInput = effectiveSnapshot
  if carriedBoundaryDirection then
    movementInput = self._tickScratch.carriedMovementInput
    -- A carried completion direction is a fresh one-shot command. Keeping
    -- raw held input here would let FieldPlayer admit its buffered direction
    -- as a walking continuation and skip the required turn.
    movementInput.heldDirection = nil
    movementInput.pressedDirection = carriedBoundaryDirection
  end
  if isApplicationForeground(self.scriptScheduler) then
    -- Runtime-owned application scripts hold ordinary directional input for
    -- their whole foreground lifetime: warp and traversal sequences drive
    -- facing and scripted motion themselves, so live steps would flap the
    -- avatar between turn frames and scripted facings (or fault against a
    -- segment beginning mid-motion). Button edges stay live for the
    -- scripts' own waits, and scripted motion still advances through the
    -- normal stepping path below with the emptied input.
    local held = self._tickScratch.heldMovementInput
    held.pressedDirection = nil
    held.heldDirection = nil
    movementInput = held
  end
  local motionAtPlayerUpdateStart = self.player.motion
  -- Avatar ownership of traversal mode: ordinary-step classification
  -- always tracks the avatar durable state, so task-driven avatar commits
  -- propagate to physics on the next idle tick without a second mode
  -- owner. Cycling, rocket, and every other durable state mean walking
  -- physics; only surfing surfs.
  if self.playerAvatar ~= nil and self.player.motion == "idle" then
    local durable = self.playerAvatar:durableState()
    self.player:setTraversalMode(durable == "surfing" and "surfing" or "walking")
    self.player:setCycling(durable == "cycling")
  end
  -- FieldSystem_TryPushIceBlock: a slide running into a pushable ice block
  -- stops on the ice and starts the push, which holds the field until the
  -- block settles; nothing else moves the player this tick.
  if
    not foregroundActive
    and self.player.motion == "idle"
    and self.player:isIceForcedMoving()
    and IceBlocks.facingBlock(self.actors, self.currentMap, self.player) ~= nil
  then
    self.player:stopForcedMovement()
    local started = self.scriptClient:startApplicationScript(BuiltinScripts.ICE_BLOCK_PUSH_SCRIPT, self.tick + 1)
    if started ~= ScriptInteractionClient.RESULTS.blocked then
      self:_advanceTick()
      return
    end
  end
  -- Strength-push arbitration: an idle player's step into an enabled
  -- strength boulder starts the single push task instead of stepping. The
  -- injected field-move port validates and queues; the session claims the
  -- foreground entry script synchronously, then consumes the attempt
  -- without stepping the player. Disarmed, busy, refused, and ordinary
  -- collision all fall through to normal movement below.
  local pushDirection = effectiveSnapshot.pressedDirection or effectiveSnapshot.heldDirection
  if self.fieldMoves ~= nil and not foregroundActive and playerStationary(self) and pushDirection then
    local boulderActorId = facingBoulder(self, pushDirection)
    if boulderActorId ~= nil then
      local attempt = self.fieldMoves:tryStrengthPush({
        boulderActorId = boulderActorId,
        direction = pushDirection,
        mapId = self.currentMap.mapId,
      })
      if type(attempt) == "table" and attempt.kind == "accepted" then
        local started = self.scriptClient:startApplicationScript(BuiltinScripts.FIELD_MOVE_ENTRY_SCRIPT, self.tick + 1)
        if started ~= ScriptInteractionClient.RESULTS.blocked then
          self:_advanceTick()
          return
        end
        self.fieldMoves:discardPending()
      end
    end
  end
  -- Disembark arbitration: a surfing player's step toward a walkable
  -- shore starts the single planned disembark instead of stepping. The
  -- injected field-move port validates and queues; the session claims
  -- the foreground entry script synchronously, then consumes the attempt
  -- without stepping the player. Refusals and ordinary water steps fall
  -- through to normal movement below (which refuses them).
  local disembarkDirection = effectiveSnapshot.pressedDirection or effectiveSnapshot.heldDirection
  if self.fieldMoves ~= nil and not foregroundActive and self.player.motion == "idle" and disembarkDirection then
    local decision = self.player:stepDecision(disembarkDirection)
    -- Source Field_PlayerAvatar_TryWaterfallUp: a facing surfer stepping
    -- south into a fall starts the unannounced descent when the party
    -- knows Waterfall; the rising fall needs the explicit field move.
    local descending = type(decision) == "table"
      and decision.kind == "field_action"
      and decision.action == "waterfall"
      and disembarkDirection == "south"
      and self.player.facing == "south"
      and self.playerAvatar ~= nil
      and self.playerAvatar:durableState() == "surfing"
    if descending or (type(decision) == "table" and decision.kind == "disembark") then
      local attempt
      if descending then
        attempt = self.fieldMoves:requestWaterfallDescent()
      else
        attempt = self.fieldMoves:requestDisembark()
      end
      if type(attempt) == "table" and attempt.kind == "accepted" then
        local started = self.scriptClient:startApplicationScript(BuiltinScripts.FIELD_MOVE_ENTRY_SCRIPT, self.tick + 1)
        if started ~= ScriptInteractionClient.RESULTS.blocked then
          self:_advanceTick()
          return
        end
        self.fieldMoves:discardPending()
      end
    end
  end

  local beforeStepX, beforeStepZ = self.player.fieldX, self.player.fieldZ
  local stepCompleted = self.player:updateFixed(movementInput, shouldRun(self, effectiveSnapshot)) == true
  self:_playInputMovementSounds()
  self:_drainSpinSlideEvents()
  if self._navigationDroveTick and not stepCompleted and self.player.motion == "idle" then
    self._navigation:observeRefusal()
  end
  if
    stepCompleted
    and (self.player.fieldX ~= beforeStepX or self.player.fieldZ ~= beforeStepZ)
    and self._navigation:isActive()
  then
    -- Only a real tile change observes an auto commit: turns complete
    -- without moving and must not consume the pending edge. A mismatch
    -- (blocked, or a multi-tile landing production never predicted)
    -- replans inside the shared budgets instead of advancing.
    self._navigation:observeCommit({
      fieldX = self.player.fieldX,
      fieldZ = self.player.fieldZ,
      surfaceId = self.player.surfaceId,
    })
  end
  if motionAtPlayerUpdateStart == "idle" and self.player.motion == "jumping" and self.audio then
    self.audio:play("SEQ_SE_DP_DANSA")
  end
  local completionDirection
  if motionAtPlayerUpdateStart == "walking" and stepCompleted then
    completionDirection = effectiveSnapshot.pressedDirection or effectiveSnapshot.heldDirection
  elseif motionAtPlayerUpdateStart == "turning" and self.player.motion == "idle" then
    completionDirection = effectiveSnapshot.pressedDirection or effectiveSnapshot.heldDirection
  end
  if stepCompleted then
    local zoneChanged = false
    if self.navigationBoundary then
      local boundaryResult = self.navigationBoundary:afterCommittedMove(self.currentMap, self.player, self.camera)
      if boundaryResult and boundaryResult.newMapId then
        zoneChanged = true
        local sourceMapId = self.currentMap.mapId
        self.currentMap = self.navigationBoundary.zoneController.currentMap
        self.transition.suppression = {
          mapId = boundaryResult.newMapId,
          fieldX = self.player.fieldX,
          fieldZ = self.player.fieldZ,
        }
        -- A seamless crossing enters the destination map before its events
        -- run: the destination transition lifecycle and its actor activation
        -- own the next ticks, and the arrival tile's event -- its coordinate
        -- event, or the passive sign it faces -- waits for them instead of
        -- resolving against a map that is not live yet.
        if self.fieldMoves ~= nil then
          self.fieldMoves:clearTransient()
        end
        self:_markEntryFlypoint()
        self.eventState:clearTempFieldEventData()
        -- The source connection entry records the arrival and the map the
        -- player left, then moves every active roamer along the route graph.
        if self.roamerTransitions ~= nil then
          self.roamerTransitions.connection(sourceMapId, boundaryResult.newMapId)
        end
        self:_announceEntryMap()
        self.mapEntryController:begin("connection")
      end
    end
    self:_emitCommittedPlayerSteps()
    if self.audio and not zoneChanged then
      self.audio:updateField()
    end
    -- Retail PlayerAvatar_UpdateMovement: an arrival on ice that slides on
    -- never ends the avatar's movement, so it raises no completed-step
    -- event; the slide's last tile off the ice does.
    if not zoneChanged and not self.player:isForcedMoving() then
      -- FieldInput_Process checks trainer sight before ProcessStep and the
      -- wild-encounter check, using the avatar's arrival tile. This is the
      -- completed-step admission point, so a trainer that sees the player on
      -- the arrival tile claims the step before coordinate scripts, warps,
      -- passive signs, or the encounter roll on that tile.
      if self._trainerSightClaim ~= nil then
        if self._trainerSightClaim() == true then
          self:cancelNavigation()
          self:_advanceTick()
          return
        end
      end
      -- The one gym mechanism owner is asked first: the source tries its
      -- completed-step action straight after the physical move and before the
      -- coordinate event, warp and ordinary-step owners run. A claimed step
      -- finishes this tick without publishing an ordinary step.
      if
        self.gymMechanism ~= nil
        and self.gymMechanism:tryClaimCompletedStep({
          mapId = self.currentMap.mapId,
          fieldX = self.player.fieldX,
          fieldZ = self.player.fieldZ,
          surfaceId = self.player.surfaceId,
          worldY = self.player.worldY,
          facing = self.player.facing,
        })
      then
        self:_advanceTick()
        return
      end
      local coordinateIntent = resolveCoordinate(self)
      if coordinateIntent then
        -- A trigger scene aborts tap-to-walk: the planner routes through
        -- its zone, but the scene owns the field once the arrival tile fires.
        self:cancelNavigation()
        consumeCoordinateIntent(self, coordinateIntent)
        self:_advanceTick()
        return
      end
      -- Standing-trigger path: a completed step onto a warp tile
      -- evaluates the HGSS step path -- north/panel/ladder-down/escalator
      -- behaviors only; direction-gated warps wait for the facing path above.
      local trigger =
        TransitionTrigger.stepPath(self.currentMap, self.player.fieldX, self.player.fieldZ, self.player.facing)
      if
        trigger
        and not hasCoordinateAt(self, self.player.fieldX, self.player.fieldZ)
        and not WarpSystem.isSuppressed(
          self.transition.suppression,
          self.currentMap.mapId,
          trigger.warp.x,
          trigger.warp.z
        )
      then
        self.transition:start(self.currentMap, trigger, self.player.facing)
        self:_advanceTick()
        return
      end
      -- A tap-to-walk leg never stops to read en route: the completed
      -- step only offers its passive sign while hand-steered. The request
      -- is still active through its arrival step, so arrivals retire
      -- quietly; tapping the sign itself still reads it.
      local passiveIntent = nil
      if self._navigation == nil or not self._navigation:isActive() then
        passiveIntent = resolvePassiveSign(self)
      end
      if passiveIntent then
        consumePassiveIntent(self, passiveIntent)
        self:_advanceTick()
        return
      end
      -- No higher-priority owner claimed this completed step: report it
      -- once for encounter admission. Claimed steps never surface, so a
      -- warp, script, or boundary never becomes a delayed encounter.
      self:_recordCommittedStep()
    end
  end
  if self._navigationDroveTick == true then
    -- An auto-driven edge never chains into an automatic next step: the
    -- generated hold clears before the next-step boundary so the
    -- controller revalidates every edge from the actual commit.
    self._boundaryMovementDirection = nil
    self._navigationDroveTick = false
  elseif completionDirection then
    self._boundaryMovementDirection = completionDirection
  end
  -- Pose clocks advance only on a tick that could change the world, so a fade or
  -- a locked transition freezes animation instead of walking it in place.
  if self.playerVisual then
    self.playerVisual:updateFixed(scriptedLocomotionAtTickStart, ordinaryStepSpeedAtTickStart)
  end
  self.camera:updateFixed(cameraTargetInto(self))
  -- The ambient phone opportunity lives at this settled boundary, after
  -- every higher-priority owner declined the tick by falling through.
  if self.incomingCalls ~= nil then
    offerPhoneOpportunity(self, self:_phoneClaimed(), playerStationary(self))
  end
  self:_advanceTick()
end

-- The render interpolation factor. The host's catch-up cap and drop branch
-- can leave a small float residual outside the tick interval, so the factor
-- is clamped defensively into [0, 1] for presentation consumers.
function FieldSession:renderAlpha()
  local alpha = self.accumulator / FieldSession.FIXED_DT
  return math.min(1, math.max(0, alpha))
end

return FieldSession
