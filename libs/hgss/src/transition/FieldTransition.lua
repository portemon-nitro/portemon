-- Owns the deterministic fade/load/swap/fade lifecycle for field warps. Map
-- projection and actor state swap through an injected commit callback only
-- while the viewport is fully black. Destination resolution and construction
-- run before the commit; a preparation failure aborts without changing live
-- map ownership. The commit is irreversible, so faults after it begins
-- propagate instead of pretending to roll back.
--
-- Door warps run the door choreography through the same lifecycle, ordered per
-- HGSS: the source door opens at start, the ingress step
-- begins only after the opening finished, the swap waits for the completed
-- ingress at full black, the destination door opens at the swap, the egress
-- begins only after the destination opening finished, the close begins only
-- after the egress movement finished, and input unlocks only when the close
-- and the fade-in are both finished. HGSS starts the source fade-out after
-- the source door opening and ingress step finish. If fade-in ends early, the
-- choreography parks in the choreo_hold phase -- fadeAlpha stays 0, input locked --
-- until the close finishes. A static door (no animation instance) has
-- isFinished() == nil, so nothing waits on it: the egress begins at the swap
-- and the close resolves immediately. The source door never closes.
--
-- The choreography facts are explicit: sourceKind (the warp's trigger
-- classification, passed down from the trigger paths -- never re-read from
-- the permission grid here), sourceDoor (resolved on the source map), and
-- destinationDoor (resolved at load on the destination map). The destination
-- egress predicate is derived from destinationDoor and the profile's
-- destination-facing semantics at its read sites. Doors are a capability
-- contract: no door resolver means no door
-- choreography at all (a headless caller states it has none, and a door-kind
-- warp degrades to a plain fade), while a supplied resolver returning no door
-- for a required door is bad data and raises. A door-kind warp
-- whose door does not resolve, an ingress step with no terrain destination
-- (surfacing when the choreography reaches the ingress, after the open
-- finished), or an egress step without a terrain destination, is a
-- data-contract failure and raises rather than silently continuing. Door
-- warps skip coordinate suppression; generic standing-tile warps keep it.
-- Nothing here knows NARC ids, animation resource numbers, NSBCA, or
-- animation-list slots: doors are the mapProps doorway API and the player is
-- the field locomotion contract.
--
-- Stair warps use the profile-owned locked source step and never use door
-- animation or coordinate compensation.
--
-- Dynamic-warp anchors (the source's 0x100) take their destination from the
-- saved dynamic-warp record the script set: the supplier is read once when the
-- transition starts, so destination demand, resolution, and the arrival facing
-- all describe one record. A resolved destination facing wins over the
-- trigger-derived facing because the source creates the arrival player with
-- the saved direction. Resolution also carries the trigger-time source facing
-- snapshot (the source records PlayerAvatar_GetFacingDirection when the warp
-- triggers), because the choreography turns the live player before the swap;
-- downstream entrance publication reads that snapshot, never the player.
--
-- Panel warps run the teleport spin around the same lifecycle when the bound
-- player offers facing + height pose control: TELE2 at each spin start, a
-- 20-tick departure rising on the height arc while turning through each
-- cardinal, the swap gated on spin completion under full black, and the
-- reversed 20-tick arrival ending facing south. A headless caller without a
-- posed player keeps the plain panel fade. The optional follower collaborator
-- ({ isPresent, recall, rejoin }) carries the ball recall and the arrival
-- rejoin through presence-gated exactly-once hooks: recall at departure start,
-- rejoin("panel") at arrival end, rejoin("preview") once the profile-8 preview
-- arrival completes or, for any other profile, once the preview itself
-- completes, and rejoin("warp") at the swap for every other ordinary
-- arrival (door, stairs, directional, generic). A door egress ends with one
-- more rejoin("egress"): the retail MoveToPlayer stacking the follower onto
-- the committed player tile. Panel and preview arrivals keep their single
-- stage-owned rejoin: the swap-time warp rejoin is skipped for them.
-- Absence or no present partner keeps current behavior. The
-- coordinator injects the collaborator over the live following-mon
-- controller; the controller's hide-until-step latch keeps the rejoined
-- follower hidden and its trail-step observation owns the reveal.

local WarpSystem = require("libs.hgss.src.transition.WarpSystem")
local AnimationClip = require("libs.assets.src.model.AnimationClip")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldTransitionProfile = require("libs.hgss.src.transition.FieldTransitionProfile")
local FieldTransitionFade = require("libs.hgss.src.transition.FieldTransitionFade")
local FieldAreaPreview = require("libs.hgss.src.transition.FieldAreaPreview")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")

local ESCALATOR_ROLE = AnimationClip.ROLES.ESCALATOR

---@class FieldTransition
---@field loader FieldMapLoader
---@field prepare fun(resolution: table<string, unknown>, facing: FieldDirection): table<string, unknown>
---@field commit fun(resolution: table<string, unknown>, facing: FieldDirection, prepared: table<string, unknown>)
---@field disposePrepared fun(resolution: table<string, unknown>?, prepared: table<string, unknown>?)? -- releases resources owned before commit
---@field produceDestination fun(sourceMap: table<string, unknown>, warp: table<string, unknown>, dynamicWarp: table<string, unknown>?): table<string, unknown>? -- begins staging the destination under the held cover, before resolution
---@field resolveDestination function
---@field dynamicWarpSource fun(): table<string, unknown>|nil -- late-read supplier of the saved dynamic-warp destination
---@field doorAt fun(runtimeMap: table<string, unknown>, fieldX: integer, fieldZ: integer): table<string, unknown>|nil -- nil = no door choreography
---@field playSound fun(soundId: string)?
---@field stopSound fun(soundId: string)?
---@field onStart fun(sourceMap: table<string, unknown>, trigger: table<string, unknown>, facing: FieldDirection)? -- invoked once per transition start, before ownership changes
---@field onProfile fun(profile: integer, phase: "exit"|"enter", family: string)? -- source-specific semantic hook
---@field onProfileMotionComplete fun(profile: integer, phase: "exit"|"enter", family: string)? -- invoked after a profile's authored motion finishes, before the destination step-off
---@field onAbort fun()? -- releases presentation state acquired by an aborted pre-commit transition
---@field cameraAdjust fun(...: unknown)? -- routes transition camera requests to the live camera and hands it back for timed choreography
---@field escalatorAt fun(runtimeMap: table<string, unknown>, fieldX: integer, fieldZ: integer): table<string, unknown>?
---@field onPanel fun(...: unknown)?
---@field player table<string, unknown>|nil -- FieldPlayer, bound by the owner across the swap
---@field phase "idle"|"await_destination_environment"|"await_source_visual"|"fade_out"|"load_destination"|"swap_map"|"fade_in"|"choreo_hold"|"preview"
---@field fadeAlpha number
---@field fade FieldTransitionFade|nil
---@field fadeStarted boolean
---@field profileId integer|nil
---@field facing FieldDirection
---@field transitionMode "fixed"|"environment"|"panel"|nil
---@field destinationFacing FieldDirection
---@field locked boolean
---@field sourceKind "door"|"stairs"|"directional"|"generic"|nil -- the trigger classification passed down
---@field sourceDoor table<string, unknown>|nil -- the resolved source door, when the source kind is a door
---@field destinationDoor table<string, unknown>|nil -- the resolved destination door, when the destination resolves one
---@field sourceChoreo "wait_open"|"wait_step"|"profile_motion"|"done"|nil -- the source-side choreography state
---@field destinationChoreo "wait_open"|"wait_step"|"wait_close"|"profile_motion"|"done"|nil -- the destination-side choreography state
---@field activeProfileSound string|nil
---@field ownsPlayerAnimationPause boolean
---@field completed table<string, unknown>?
---@field error unknown?
---@field warpContext table<string, unknown>?
---@field suppression table<string, unknown>?
---@field destinationAnchorY number?
---@field destinationStairPresentationStart table<string, unknown>?
---@field prepared table<string, unknown>?
---@field sourceMap RuntimeFieldMap?
---@field sourceWarp table<string, unknown>?
---@field trigger table<string, unknown>? -- the trigger record that started the transition; retained across the metadata wait
---@field coveredSwap boolean -- true while a covered scripted swap owns the lifecycle: destination resolution/commit run, but no FieldTransitionFade is created or advanced because an external screen cover already owns visibility
---@field dynamicWarp table<string, unknown>|nil -- the saved dynamic-warp destination, resolved once when the transition starts and handed to destination demand and resolution
---@field clock fun(): number? -- measured-time source bounding one staging slice; defaults to the monotonic presentation clock
---@field _clock fun(): number -- measured-time source bounding one staging slice
---@field _destinationSliceDeadline number? -- staging bound of the current host update, shared by its fixed ticks; nil until the first drive of the update
---@field _perfWait string? -- actually pending readiness category observed on the last tick, nil while authored motion owns the field
---@field selectPreview fun(sourceMap: RuntimeFieldMap, destinationMap: RuntimeFieldMap, profileId: integer|nil): { imageKey: string, timeSlot: integer, profileId: integer|nil }? -- post-commit source-selected area-preview selector
---@field follower { isPresent: fun(): boolean, recall: fun(), rejoin: fun(reason: string) }? -- optional presence-gated follower collaborator: panel departure recall, panel/preview arrival rejoin
---@field preview FieldAreaPreview? the active time-aware area preview, nil outside the preview substate
---@field previewArrival "returning"|"done"? the preview-owned profile-8 arrival state
---@field _panelSpin { stage: "departure"|"arrival", frame: integer, baseY: number, entryIndex: integer }? -- the panel-warp teleport spin state, nil outside the spin or without a posed player
---@field _outdoorCamera table<string, unknown>? -- live camera driving the outdoor white-fade angle choreography, returned by cameraAdjust
---@field _outdoorExitSteps integer? -- exit source frames stepped so far; nil while the exit choreography is inactive
---@field _outdoorEnterSteps integer? -- enter source frames stepped so far; nil while the enter choreography is inactive
---@field _outdoorEnterDestination integer? -- destination raw angle captured at the swap; the enter must restore it exactly
---@field escalator table<string, unknown>?
---@field destinationWarpX integer?
---@field destinationWarpZ integer?
local FieldTransition = {}
FieldTransition.__index = FieldTransition

-- Nominal real seconds one covered staging drive may spend advancing the
-- staged destination. The cover hides the work, and the slice keeps input
-- handling and the source session responsive while it runs. A private policy,
-- not a contract: readiness, ordering, and publication are unchanged, and
-- source tick and fade timing stay on the source clock.
local DESTINATION_STAGE_SLICE_SECONDS = 0.008

-- Advance the staged destination under the held cover in single integral
-- units until it is ready, the task reports no progress while pending, or
-- the host update's slice expires. Zero work while not ready yields instead
-- of spinning; a task that turns ready on zero work still completes. The
-- slice starts at the first drive of a host update and is shared by every
-- fixed tick of that update: once expired, later catch-up ticks yield without
-- staging until the host begins its next update. Staging failures propagate
-- to the caller's abort path.
---@param self FieldTransition
---@param stage table<string, unknown> staged destination window
---@return boolean ready
local function advanceDestinationSlice(self, stage)
  local clock = self._clock
  local deadline = self._destinationSliceDeadline
  if deadline == nil then
    deadline = clock() + DESTINATION_STAGE_SLICE_SECONDS
    self._destinationSliceDeadline = deadline
  end
  while not stage:isReady() and clock() < deadline do
    local advanced, consumed = pcall(stage.advance, stage, 1)
    if not advanced then
      error(consumed, 0)
    end
    assert(type(consumed) == "number" and consumed >= 0, "destination staging consumed an invalid step count")
    if consumed == 0 then
      break
    end
  end
  return stage:isReady()
end

-- Opens a host update: the next staging drive starts a fresh slice that the
-- update's fixed ticks share. The host calls it once per update, before its
-- fixed ticks; source tick and fade timing are unaffected.
function FieldTransition:beginHostUpdate()
  self._destinationSliceDeadline = nil
end

FieldTransition.PHASES = {
  idle = "idle",
  await_destination_environment = "await_destination_environment",
  await_source_visual = "await_source_visual",
  fade_out = "fade_out",
  fade_in = "fade_in",
  load_destination = "load_destination",
  swap_map = "swap_map",
  choreo_hold = "choreo_hold",
  preview = "preview",
}

function FieldTransition.new(options)
  assert(options and options.loader, "field transition loader required")
  assert(
    type(options.loader.requestWarp) == "function",
    "field transition loader prepares destinations through requestWarp"
  )
  assert(type(options.prepare) == "function", "field transition prepare callback required")
  assert(type(options.commit) == "function", "field transition commit callback required")
  return setmetatable({
    loader = options.loader,
    resolveDestination = options.resolveDestination or WarpSystem.resolveDestination,
    dynamicWarpSource = options.dynamicWarp,
    prepare = options.prepare,
    commit = options.commit,
    disposePrepared = options.disposePrepared,
    produceDestination = options.produceDestination,
    doorAt = options.doorAt,
    playSound = options.playSound,
    stopSound = options.stopSound,
    onStart = options.onStart, -- invoked once per transition start, before ownership changes
    onProfile = options.onProfile,
    onProfileMotionComplete = options.onProfileMotionComplete,
    onAbort = options.onAbort,
    cameraAdjust = options.cameraAdjust,
    escalatorAt = options.escalatorAt,
    onPanel = options.onPanel,
    selectPreview = options.selectPreview,
    follower = options.follower,
    player = options.player,
    waitsForDoorVisual = options.waitsForDoorVisual,
    profileId = nil,
    transitionMode = nil,
    destinationFacing = nil,
    destinationAnchorY = nil,
    destinationStairPresentationStart = nil,
    phase = FieldTransition.PHASES.idle,
    locked = false,
    sourceKind = nil,
    sourceDoor = nil,
    destinationDoor = nil,
    sourceChoreo = nil,
    destinationChoreo = nil,
    fadeAlpha = 0,
    fade = nil,
    fadeStarted = false,
    activeProfileSound = nil,
    ownsPlayerAnimationPause = false,
    escalator = nil,
    coveredSwap = false,
    dynamicWarp = nil,
    preview = nil,
    previewArrival = nil,
    _panelSpin = nil,
    _outdoorCamera = nil,
    _outdoorExitSteps = nil,
    _outdoorEnterSteps = nil,
    _outdoorEnterDestination = nil,
    destinationStage = nil,
    destinationStageStarted = false,
    _perfWait = nil,
    _clock = options.clock or love.timer.getTime,
    _destinationSliceDeadline = nil,
  }, FieldTransition)
end

function FieldTransition:presentationStatus()
  local fade = self.fade and self.fade:status()
    or {
      coefficient = self.fadeAlpha * 16,
      color = 0,
      direction = "out",
      completed = false,
    }
  local phase = tostring(self.phase)
  if self.sourceChoreo == "wait_open" then
    phase = "door_open"
  elseif self.sourceChoreo == "wait_step" then
    phase = "door_ingress"
  end
  local overlay
  if self.fade and fade.coefficient > 0 and (not fade.completed or fade.direction == "out") then
    local channel = fade.color == 0x7FFF and 1 or 0
    overlay = { r = channel, g = channel, b = channel, a = math.min(1, math.max(0, fade.coefficient / 16)) }
  end
  local fadeMode
  if self.profileId ~= nil then
    local family = FieldTransitionProfile.ROUTINE_FAMILIES[self.profileId]
    fadeMode = family ~= nil and family.fadeMode or nil
  end
  return {
    phase = phase,
    coefficient = fade.coefficient,
    color = fade.color,
    direction = fade.direction,
    completed = fade.completed,
    fadeMode = fadeMode,
    overlay = overlay,
    preview = self.preview and self.preview:status() or nil,
    entryAction = self.profileId == FieldTransitionProfile.DOOR and "step_down" or nil,
  }
end

---@param self FieldTransition
---@return { ["exit"]: string, ["enter"]: string, exitSound: string?, enterSound: string?, adjustment: string?, fadeColor: integer?, entryAction: string? }
local function profileFamily(self)
  return assert(FieldTransitionProfile.ROUTINE_FAMILIES[self.profileId], "transition profile routine missing")
end

---@param self FieldTransition
---@param phase "exit"|"enter"
local function invokeProfile(self, phase)
  local family = profileFamily(self)[phase]
  local profileId = assert(self.profileId)
  if self.onProfile then
    self.onProfile(profileId, phase, family)
  end
end

---@param self FieldTransition
---@param phase "exit"|"enter"
local function notifyProfileMotionComplete(self, phase)
  if not self.onProfileMotionComplete then
    return
  end
  local family = profileFamily(self)[phase]
  self.onProfileMotionComplete(assert(self.profileId), phase, family)
end

-- Retail panel-warp teleport spin (the retail ROM's panel warp spin pair): 20 fixed ticks per side, the
-- TELE2 cue at each spin start, quarter-turn beats across the departure, the
-- quadratic height arc, the swap gated on spin completion, and the reversed
-- arrival ending facing south. Beats run at frames 6/11/16 so the departure
-- visits each cardinal exactly once per spin.
local PANEL_SPIN_FRAMES = 20
local PANEL_SPIN_HEIGHT = 2
local SPIN_ORDER_CCW = { "north", "west", "south", "east" }
local SPIN_ORDER_CW = { "north", "east", "south", "west" }

local function followerPresent(self)
  local follower = self.follower
  if follower == nil or type(follower.isPresent) ~= "function" then
    return false
  end
  return follower.isPresent() == true
end

local function followerRecall(self)
  if not followerPresent(self) then
    return
  end
  local follower = assert(self.follower, "follower presence implies the collaborator")
  follower.recall()
end

local function followerRejoin(self, reason)
  if not followerPresent(self) then
    return
  end
  local follower = assert(self.follower, "follower presence implies the collaborator")
  follower.rejoin(reason)
end

-- The spin drives facing + height directly on the bound player, so it needs
-- that pose control. A headless caller without a posed player keeps the plain
-- panel fade; the panel lifecycle pins never grow a speculative effect.
local function panelSpinSupported(self)
  local player = self.player
  return player ~= nil and type(player.turn) == "function" and type(player.worldY) == "number"
end

local function spinOrderIndex(facing, order)
  for index, direction in ipairs(order) do
    if direction == facing then
      return index
    end
  end
  return nil
end

local function beginPanelDepartureSpin(self)
  local player = assert(self.player, "panel departure spin requires the bound player")
  if self.playSound then
    self.playSound("SEQ_SE_DP_TELE2")
  end
  followerRecall(self)
  self._panelSpin = {
    stage = "departure",
    frame = 0,
    baseY = player.worldY,
    entryIndex = assert(spinOrderIndex(self.facing, SPIN_ORDER_CCW), "panel spin requires a cardinal entry facing"),
  }
  self.sourceChoreo = "panel_spin"
end

local function beginPanelArrivalSpin(self)
  if self._panelSpin == nil or not panelSpinSupported(self) then
    self._panelSpin = nil
    return
  end
  local player = assert(self.player, "panel arrival spin requires the rebound player")
  if self.playSound then
    self.playSound("SEQ_SE_DP_TELE2")
  end
  local baseY = player.worldY
  player.worldY = baseY + PANEL_SPIN_HEIGHT
  self._panelSpin = {
    stage = "arrival",
    frame = 0,
    baseY = baseY,
    entryIndex = assert(spinOrderIndex(player.facing, SPIN_ORDER_CW), "panel spin requires a cardinal entry facing"),
  }
  self.destinationChoreo = "panel_spin"
end

local function beginProfileMotion(self, phase)
  if self.profileId == FieldTransitionProfile.HORIZONTAL_STAIRS then
    if phase == "exit" then
      assert(self.player and type(self.player.beginTransitionStep) == "function", "stair transition step required")
      local started = self.player:beginTransitionStep(self.facing)
      if not started then
        Errors.raise(
          FieldErrors.MAP_TRANSITION_INGRESS_FAILED,
          "horizontal stair source step resolves no terrain destination",
          {
            mapId = self.sourceMap.mapId,
            warpId = self.sourceWarp.index,
            x = self.sourceWarp.x,
            z = self.sourceWarp.z,
            direction = self.facing,
          }
        )
      end
      return true
    end
    assert(self.player and type(self.player.beginTransitionHeldStair) == "function", "held-stair presentation required")
    assert(self.destinationStairPresentationStart, "held-stair presentation start required")
    return self.player:beginTransitionHeldStair(self.destinationStairPresentationStart, self.destinationFacing)
  end
  if self.profileId == FieldTransitionProfile.ESCALATOR then
    assert(self.escalatorAt, "escalator prop resolver required")
    local map, x, z = assert(self.sourceMap), self.sourceWarp.x, self.sourceWarp.z
    if phase == "enter" then
      local resolution = assert(self.resolution)
      map, x, z = assert(resolution.destinationMap), resolution.fieldX, resolution.fieldZ
    end
    self.escalator = self.escalatorAt(map, x, z)
    assert(self.escalator, "escalator transition prop required")
    assert(type(self.escalator.play) == "function", "escalator prop playback required")
    assert(type(self.escalator.isFinished) == "function", "escalator prop completion required")
    assert(self.player and type(self.player.pauseTransitionAnimation) == "function", "escalator player pause required")
    assert(
      self.player and type(self.player.resumeTransitionAnimation) == "function",
      "escalator player resume required"
    )
    assert(self.player and type(self.player.beginTransitionStep) == "function", "escalator step required")
    self.escalator:play(ESCALATOR_ROLE, { loopMode = "once" })
    self.player:pauseTransitionAnimation()
    self.ownsPlayerAnimationPause = true
    local direction = phase == "exit" and self.facing or self.destinationFacing
    local started = self.player:beginTransitionStep(direction)
    assert(started, "escalator transition step could not start")
    if phase == "exit" and self.playSound then
      assert(self.stopSound, "escalator transition sound stop callback required")
      self.playSound(FieldTransitionProfile.ROUTINE_FAMILIES[self.profileId].exitSound)
      self.activeProfileSound = FieldTransitionProfile.ROUTINE_FAMILIES[self.profileId].exitSound
    end
    return started
  end
  if self.profileId == FieldTransitionProfile.LADDER or self.profileId == FieldTransitionProfile.LADDER_DOWN then
    if phase == "exit" then
      assert(self.player, "ladder exit player required")
      local method = self.profileId == FieldTransitionProfile.LADDER and self.player.beginTransitionLadderExit
        or self.player.beginTransitionLadderDownExit
      assert(self.player and type(method) == "function", "ladder exit motion required")
      -- ExitSinking faces north before sinking; the ascent keeps its
      -- trigger facing.
      local exitFacing = self.profileId == FieldTransitionProfile.LADDER_DOWN and "north" or self.facing
      return method(self.player, exitFacing)
    end
    assert(self.player and type(self.player.beginTransitionVerticalReturn) == "function", "ladder return required")
    return self.player:beginTransitionVerticalReturn(self.destinationAnchorY)
  end
  return false
end

local function advanceProfileMotion(self)
  if self.player and (self.player.motion == "transition" or self.player.motion == "walking") then
    return self.player:updateFixed({})
  end
  return false
end

local function startFade(self, direction, color)
  if self.fadeStarted and self.fade and not self.fade:status().completed then
    return
  end
  self.fade = FieldTransitionFade.new({ direction = direction, color = color })
  self.fadeStarted = true
end

local function advanceFade(self)
  if not self.fadeStarted or not self.fade then
    return
  end
  self.fade:updateSourceFrame()
  self.fadeAlpha = self.fade:status().coefficient / 16
end

local function stopProfileSound(self)
  if not self.activeProfileSound then
    return
  end
  assert(self.stopSound, "profile transition sound stop callback required")
  self.stopSound(self.activeProfileSound)
  self.activeProfileSound = nil
end

local function advancePanelDepartureSpin(self)
  local spin = assert(self._panelSpin, "panel departure spin requires its spin state")
  local player = assert(self.player, "panel departure spin requires the bound player")
  assert(type(player.turn) == "function", "panel departure spin requires the player turn")
  spin.frame = spin.frame + 1
  if spin.frame == 6 or spin.frame == 11 or spin.frame == 16 then
    local beat = (spin.frame == 6 and 1) or (spin.frame == 11 and 2) or 3
    player:turn(SPIN_ORDER_CCW[((spin.entryIndex - 1 + beat) % 4) + 1])
  end
  local frame = math.min(spin.frame, PANEL_SPIN_FRAMES)
  player.worldY = spin.baseY + PANEL_SPIN_HEIGHT * frame * (PANEL_SPIN_FRAMES - frame) / 100
  if spin.frame >= PANEL_SPIN_FRAMES then
    self.sourceChoreo = "done"
    startFade(self, "out", 0)
  end
end

local function advancePanelArrivalSpin(self)
  local spin = assert(self._panelSpin, "panel arrival spin requires its spin state")
  local player = assert(self.player, "panel arrival spin requires the bound player")
  assert(type(player.turn) == "function", "panel arrival spin requires the player turn")
  spin.frame = spin.frame + 1
  if spin.frame == 6 or spin.frame == 11 then
    local beat = (spin.frame == 6 and 1) or 2
    player:turn(SPIN_ORDER_CW[((spin.entryIndex - 1 + beat) % 4) + 1])
  end
  local frame = math.min(spin.frame, PANEL_SPIN_FRAMES)
  player.worldY = spin.baseY + PANEL_SPIN_HEIGHT * (PANEL_SPIN_FRAMES - frame) / PANEL_SPIN_FRAMES
  if spin.frame >= PANEL_SPIN_FRAMES then
    player:turn("south")
    player.worldY = spin.baseY
    followerRejoin(self, "panel")
    self.destinationChoreo = "done"
    startFade(self, "in", 0)
  end
end

-- The outdoor white-fade transition tilts the live camera perspective
-- while the fade runs. The transition owns the per-frame counters and the
-- captured destination angle; the camera owns the angle value and its
-- projection invalidation. The coordinator seam hands back the live camera
-- it routed to -- a seam without a live camera (nil return) runs the
-- ordinary white fade with no angle choreography. Covered swaps never
-- reach this path: they carry no profile and run no fade here.
local function captureOutdoorCamera(self, family)
  if not self.cameraAdjust then
    return nil
  end
  return self.cameraAdjust(self.profileId, family.adjustment, self.player)
end

local function beginOutdoorExit(self, family)
  self._outdoorCamera = captureOutdoorCamera(self, family)
  if self._outdoorCamera ~= nil then
    self._outdoorExitSteps = 0
  end
end

local function beginOutdoorEnter(self, camera)
  if camera == nil then
    self._outdoorCamera = nil
    self._outdoorExitSteps = nil
    return
  end
  self._outdoorCamera = camera
  self._outdoorExitSteps = nil
  self._outdoorEnterDestination = camera:rawPerspective()
  camera:adjustRawPerspective(-96)
  self._outdoorEnterSteps = 0
end

local function stepOutdoorCamera(self)
  if self.profileId ~= 5 or self.coveredSwap then
    return
  end
  local camera = self._outdoorCamera
  if camera == nil then
    return
  end
  if self._outdoorEnterSteps ~= nil then
    if self._outdoorEnterSteps * 16 < 96 then
      camera:adjustRawPerspective(16)
      self._outdoorEnterSteps = self._outdoorEnterSteps + 1
    end
    return
  end
  if self._outdoorExitSteps ~= nil and self.phase == FieldTransition.PHASES.fade_out then
    if self._outdoorExitSteps * 12 <= 96 then
      camera:adjustRawPerspective(-12)
      self._outdoorExitSteps = self._outdoorExitSteps + 1
    end
  end
end

-- A post-swap failure leaves the transition locked with live destination
-- state, so an active enter offset must be handed back before the failure
-- propagates. Pre-swap failures abort through _abort instead and never
-- reach an enter offset.
local function restoreOutdoorEnter(self)
  if self._outdoorEnterSteps == nil then
    return
  end
  local camera, destination = self._outdoorCamera, self._outdoorEnterDestination
  self._outdoorCamera = nil
  self._outdoorExitSteps = nil
  self._outdoorEnterSteps = nil
  self._outdoorEnterDestination = nil
  if camera ~= nil and destination ~= nil then
    local delta = destination - camera:rawPerspective()
    if delta ~= 0 then
      camera:adjustRawPerspective(delta)
    end
  end
end

local function resumeOwnedPlayerAnimation(self)
  if not self.ownsPlayerAnimationPause then
    return
  end
  assert(self.player and type(self.player.resumeTransitionAnimation) == "function", "escalator player resume required")
  self.player:resumeTransitionAnimation()
  self.ownsPlayerAnimationPause = false
end

local function resetTransient(self)
  resumeOwnedPlayerAnimation(self)
  stopProfileSound(self)
  self.fadeAlpha = 0
  self.fade = nil
  self.fadeStarted = false
  self.sourceDoor = nil
  self.destinationDoor = nil
  self.sourceChoreo = nil
  self.destinationChoreo = nil
  self.destinationAnchorY = nil
  self.destinationStairPresentationStart = nil
  self.escalator = nil
  self.progressTicks = 0
  self.coveredSwap = false
  self.dynamicWarp = nil
  self.trigger = nil
  self.preview = nil
  self.previewArrival = nil
  self._panelSpin = nil
  self._outdoorCamera = nil
  self._outdoorExitSteps = nil
  self._outdoorEnterSteps = nil
  self._outdoorEnterDestination = nil
  if self.destinationStage ~= nil and type(self.destinationStage.release) == "function" then
    pcall(self.destinationStage.release, self.destinationStage)
  end
  self.destinationStage = nil
  self.destinationStageStarted = false
  self._destinationSliceDeadline = nil
  self._perfWait = nil
end

-- Keep the destination warp resolution as the logical anchor and retain the
-- adjacent stair cell only as the visual start of destination presentation.
local function adjustHorizontalStairDestination(self, resolution)
  assert(resolution.destinationWarp, "horizontal stair destination warp required")
  local localX, localZ =
    FieldCoordinates.fieldToLocal(resolution.destinationMap, resolution.destinationWarp.x, resolution.destinationWarp.z)
  local behavior = resolution.destinationMap.collision:getLocal(localX, localZ).behavior
  local deltaX, facing
  if behavior == MetatileBehavior.BEHAVIOR.WARP_STAIRS_EAST then
    deltaX, facing = 1, "west"
  elseif behavior == MetatileBehavior.BEHAVIOR.WARP_STAIRS_WEST then
    deltaX, facing = -1, "east"
  else
    error("horizontal stair destination has no stair behavior", 0)
  end
  local fieldX = resolution.destinationWarp.x + deltaX
  local fieldZ = resolution.destinationWarp.z
  local adjustedLocalX, adjustedLocalZ = FieldCoordinates.fieldToLocal(resolution.destinationMap, fieldX, fieldZ)
  local sample = SurfaceResolver.new(resolution.destinationMap.terrain):resolve({
    localX = adjustedLocalX + FieldCoordinates.TILE_CENTER_OFFSET,
    localZ = adjustedLocalZ + FieldCoordinates.TILE_CENTER_OFFSET,
    currentY = resolution.worldY,
  })
  self.destinationStairPresentationStart =
    FieldCoordinates.fieldToWorld(resolution.destinationMap, fieldX, fieldZ, sample.worldY)
  self.destinationFacing = facing
  self.destinationWarpX = resolution.destinationWarp.x
  self.destinationWarpZ = resolution.destinationWarp.z
end

-- Ladder arrivals are placed off the floor at the destination anchor and
-- always face north until their step-off: retail PlaceBelowFloor and
-- PlaceAboveFloor replace the location direction with DIR_NORTH.
local function adjustVerticalDestination(self, resolution)
  self.destinationAnchorY = resolution.worldY
  local offset = self.profileId == FieldTransitionProfile.LADDER and -2 or 2
  resolution.worldY = resolution.worldY + offset
  self.destinationFacing = "north"
end

-- The destination map profile selection asks about. A dynamic anchor's 0x100
-- warp names the 0xFFF sentinel map header, which names no map: the saved
-- destination record is the only destination identity it has.
---@param self FieldTransition
---@return integer|string
local function effectiveDestinationMapId(self)
  local warp = assert(self.sourceWarp, "profile selection requires the source warp")
  if warp.destinationWarpId == WarpSystem.DYNAMIC_WARP_SENTINEL then
    return WarpSystem.dynamicWarpRecord(self.sourceMap, warp, self.dynamicWarp).map
  end
  return warp.destinationMapId
end

local function selectProfile(trigger)
  local descriptor = trigger.transition
  if not descriptor then
    -- Scripted/plain callers have no source classification. They use the
    -- ordinary field-warp lifecycle, which is distinct from numeric profile
    -- 0 and therefore does not emit profile-0 exit audio.
    if trigger.kind == "door" then
      return FieldTransitionProfile.DOOR, "fixed"
    end
    if trigger.kind == "stairs" then
      return FieldTransitionProfile.HORIZONTAL_STAIRS, "fixed"
    end
    return nil, FieldTransitionProfile.MODE_PANEL
  end
  assert(
    descriptor.mode == FieldTransitionProfile.MODE_FIXED
      or descriptor.mode == FieldTransitionProfile.MODE_ENVIRONMENT
      or descriptor.mode == FieldTransitionProfile.MODE_PANEL,
    "unknown field transition mode"
  )
  if descriptor.mode == FieldTransitionProfile.MODE_FIXED then
    assert(
      FieldTransitionProfile.isValid(descriptor.profile),
      "fixed field transition profile must be an integer from 0 through 8"
    )
    return descriptor.profile, descriptor.mode
  end
  assert(descriptor.mode == FieldTransitionProfile.MODE_PANEL, "environment mode is resolved by its metadata demand")
  return nil, descriptor.mode
end

-- Environment-mode selection needs the destination's generated environment
-- metadata. That record can still be compiling when a script selected the
-- destination, so the read is the loader's non-blocking demand: it enrolls the
-- destination logical closure and reports readiness instead of reading a
-- not-yet-published record. Only this demand is caught -- the source record and
-- the profile pair keep their synchronous contract failures.
---@param self FieldTransition
---@return boolean ready
---@return integer|string|nil destinationMapId
---@return string|nil destinationEnvironment
---@return string|nil failure
local function demandDestinationEnvironment(self)
  local destinationMapId = effectiveDestinationMapId(self)
  local ready, destinationEnvironment, failure = self.loader:requestTransitionEnvironment(destinationMapId)
  return ready, destinationMapId, destinationEnvironment, failure
end

-- Resolve the transition profile before any ownership change. Environment mode
-- is the only mode that reads destination state; every other mode is decided
-- from the trigger alone. A destination that is still compiling keeps the field
-- locked on await_destination_environment and the caller retries until its
-- metadata demand publishes; missing or failing destination state aborts
-- through the ordinary pre-commit boundary.
---@param self FieldTransition
---@return boolean profile selected
local function beginProfile(self)
  local sourceMap = assert(self.sourceMap, "profile selection requires its source map")
  local trigger = assert(self.trigger, "profile selection requires its trigger")
  local descriptor = trigger.transition
  if descriptor == nil or descriptor.mode ~= FieldTransitionProfile.MODE_ENVIRONMENT then
    self.profileId, self.transitionMode = selectProfile(trigger)
    return true
  end
  local sourceEnvironment = sourceMap.fieldData and sourceMap.fieldData.transitionEnvironment
  assert(sourceEnvironment, "source transition environment required")
  assert(type(self.loader.requestTransitionEnvironment) == "function", "field map transition metadata demand required")
  self._perfWait = nil
  local ok, ready, destinationMapId, destinationEnvironment, failure = pcall(demandDestinationEnvironment, self)
  if not ok then
    self:_abort(ready)
    return false
  end
  if failure ~= nil then
    self:_abort(failure)
    return false
  end
  if not ready then
    self.phase = FieldTransition.PHASES.await_destination_environment
    self.locked = true
    self._perfWait = "compilation"
    return false
  end
  self.profileId = FieldTransitionProfile.selectEnvironment(sourceEnvironment, assert(destinationEnvironment), {
    sourceMapId = sourceMap.mapId,
    destinationMapId = destinationMapId,
    sourceEnvironment = sourceEnvironment,
    destinationEnvironment = destinationEnvironment,
  })
  self.transitionMode = descriptor.mode
  return true
end

-- Begin the source choreography: resolve the source door at the warp tile and
-- start its opening animation. The scripted ingress step is NOT started here
-- -- it waits for the opening to finish (advanceSourceChoreo), per HGSS.
-- Every production composition supplies a real door resolver (headless or
-- presentation), so a door-kind warp that fails to resolve a door -- whether
-- because no resolver was supplied at all, or a supplied resolver returns
-- none -- is a generated-data failure, not a headless capability gap: it
-- raises rather than degrading to a plain fade or a synthetic open sound.
-- Stair warps instead take movement ownership with their locked source step
-- and do not use the door choreography. Stairs require a player (production
-- FieldRuntime always binds one): a missing player is a programming fault.
local function beginSourceChoreography(self)
  local kind = self.sourceKind
  if kind == "door" then
    -- A door-kind warp always requires a resolved door: production
    -- FieldRuntime supplies a real resolver unconditionally (headless or
    -- presentation), so an absent resolver is the same generated-data
    -- failure as a resolver that returns no door for the tile -- neither
    -- degrades to a plain fade or a synthetic open sound.
    local door = self.doorAt and self.doorAt(self.sourceMap, self.sourceWarp.x, self.sourceWarp.z)
    if not door then
      Errors.raise(
        FieldErrors.MAP_TRANSITION_UNRESOLVED_SOURCE_DOOR,
        "door-kind warp on map "
          .. self.sourceMap.mapId
          .. " at ("
          .. self.sourceWarp.x
          .. ","
          .. self.sourceWarp.z
          .. ") resolves no door placement",
        { mapId = self.sourceMap.mapId, x = self.sourceWarp.x, z = self.sourceWarp.z }
      )
    end
    self.sourceDoor = door
    local sound = door:open()
    if sound and self.playSound then
      self.playSound(sound)
    end
    self.sourceChoreo = "wait_open"
    return
  end
  if self.transitionMode == FieldTransitionProfile.MODE_PANEL then
    if panelSpinSupported(self) then
      beginPanelDepartureSpin(self)
      return
    end
    startFade(self, "out", 0)
    return
  end
  invokeProfile(self, "exit")
  local family = profileFamily(self)
  if
    family.exitSound
    and kind ~= "door"
    and self.profileId ~= FieldTransitionProfile.HORIZONTAL_STAIRS
    and self.profileId ~= FieldTransitionProfile.ESCALATOR
    and self.profileId ~= FieldTransitionProfile.LADDER
    and self.profileId ~= FieldTransitionProfile.LADDER_DOWN
    and self.playSound
  then
    self.playSound(family.exitSound)
  end
  if kind ~= "door" and self.profileId ~= FieldTransitionProfile.HORIZONTAL_STAIRS then
    if
      self.profileId ~= FieldTransitionProfile.LADDER
      and self.profileId ~= FieldTransitionProfile.LADDER_DOWN
      and self.profileId ~= FieldTransitionProfile.ESCALATOR
    then
      startFade(self, "out", family.fadeColor or 0)
    end
  end
  if self.profileId == 5 then
    beginOutdoorExit(self, family)
  end
  if beginProfileMotion(self, "exit") then
    self.sourceChoreo = "profile_motion"
  end
end

-- Advance the source choreography by one tick: wait_open resolves when the
-- opening finished -- a static door reports nil isFinished, so nothing waits
-- on it -- and begins the scripted ingress step; an ingress step with no
-- terrain destination is a data-contract failure raised here, when the
-- choreography reaches it, not at transition start. wait_step advances the
-- player's step and resolves done when the movement finished.
local function advanceSourceChoreo(self)
  if self.sourceChoreo == "panel_spin" then
    advancePanelDepartureSpin(self)
    return
  end
  if self.sourceChoreo == "profile_motion" then
    if self.profileId == FieldTransitionProfile.ESCALATOR and not self.fadeStarted then
      local family = profileFamily(self)
      startFade(self, "out", family.fadeColor or 0)
    end
    advanceProfileMotion(self)
    if not self.player or (self.player.motion ~= "transition" and self.player.motion ~= "walking") then
      if self.profileId == FieldTransitionProfile.ESCALATOR then
        local propFinished = not self.escalator or self.escalator:isFinished(ESCALATOR_ROLE) ~= false
        if propFinished and self.fadeAlpha == 1 then
          resumeOwnedPlayerAnimation(self)
          stopProfileSound(self)
          notifyProfileMotionComplete(self, "exit")
          self.sourceChoreo = "done"
        end
        return
      end
      if not self.escalator or self.escalator:isFinished(ESCALATOR_ROLE) ~= false then
        notifyProfileMotionComplete(self, "exit")
        self.sourceChoreo = "done"
      end
    end
    return
  end
  if self.sourceChoreo == "wait_open" then
    assert(self.sourceDoor, "wait_open always carries the resolved source door")
    local finished = self.sourceDoor:isFinished()
    if finished ~= false then
      assert(self.player and type(self.player.scriptedStep) == "function", "door ingress player required")
      local ok = self.player:scriptedStep("north")
      if not ok then
        Errors.raise(
          FieldErrors.MAP_TRANSITION_INGRESS_FAILED,
          "the ingress step from the door anchor resolves no terrain destination",
          { mapId = self.sourceMap.mapId, x = self.sourceWarp.x, z = self.sourceWarp.z }
        )
      end
      self.sourceChoreo = "wait_step"
    end
    return
  end
  if self.sourceChoreo == "wait_step" then
    if self.player and self.player.motion == "walking" then
      self.player:updateFixed({})
    end
    if not self.player or self.player.motion ~= "walking" then
      self.sourceChoreo = "done"
    end
  end
end

-- At load: resolve the destination door. A destination door alone can activate
-- the choreography (the Elm Lab exit pattern: a non-door source warp whose
-- destination tile is a door), and a source-door warp still has a destination
-- side to prepare. Resolved once here (the load phase runs a single tick),
-- opened after the swap.
local function detectDestinationDoor(self)
  if self.sourceKind == "stairs" or not self.doorAt or not self.resolution.destinationWarp then
    return
  end
  self.destinationDoor =
    self.doorAt(self.resolution.destinationMap, self.resolution.destinationWarp.x, self.resolution.destinationWarp.z)
end

local function needsDoorlessDoorEnterStep(self)
  return self.destinationDoor == nil
    and self.profileId == FieldTransitionProfile.DOOR
    and self.destinationFacing == "south"
end

-- After the swap: open the destination door (its opening runs inside the
-- fade-in) and start the destination choreography. The egress step begins
-- only once the opening finished (advanceDestinationChoreo) -- a static door
-- has nothing to wait for, so it begins at the swap.
local function beginDestinationChoreography(self)
  self.destinationChoreo = "wait_open"
  if self.destinationDoor then
    local sound = self.destinationDoor:open()
    if sound and self.playSound and self.destinationDoor ~= self.sourceDoor then
      self.playSound(sound)
    end
  end
end

-- Advance the destination choreography by one tick: wait_open resolves when
-- there is no door or its opening finished (a static door reports nil
-- isFinished, so nothing waits on it) and begins the south scripted egress
-- step; a failed egress step is a data-contract failure. wait_step advances
-- the player's step, closes the destination door once the movement finished (no
-- door: nothing to close, done), and wait_close resolves when the closing
-- finished -- nil isFinished (static door) resolves immediately.
local function advanceDestinationChoreo(self)
  if self.destinationChoreo == "panel_spin" then
    advancePanelArrivalSpin(self)
    return
  end
  if self.destinationChoreo == "profile_motion" then
    advanceProfileMotion(self)
    if not self.player or (self.player.motion ~= "transition" and self.player.motion ~= "walking") then
      if self.profileId == FieldTransitionProfile.ESCALATOR then
        if self.escalator and self.escalator:isFinished(ESCALATOR_ROLE) == false then
          return
        end
        resumeOwnedPlayerAnimation(self)
      end
      notifyProfileMotionComplete(self, "enter")
      if self.profileId == FieldTransitionProfile.LADDER or self.profileId == FieldTransitionProfile.LADDER_DOWN then
        local direction = self.profileId == FieldTransitionProfile.LADDER and "north" or "south"
        assert(self.player and type(self.player.beginTransitionStep) == "function", "ladder destination step required")
        local ok = self.player:beginTransitionStep(direction)
        if not ok then
          Errors.raise(
            FieldErrors.MAP_TRANSITION_EGRESS_FAILED,
            "the ladder destination step resolves no terrain destination",
            { mapId = self.resolution.destinationMap.mapId, direction = direction }
          )
        end
        self.destinationChoreo = "profile_step"
      else
        self.destinationChoreo = "done"
      end
    end
    return
  end
  if self.destinationChoreo == "profile_step" then
    if self.player and self.player.motion == "walking" then
      self.player:updateFixed({})
    end
    if not self.player or self.player.motion ~= "walking" then
      self.destinationChoreo = "done"
    end
    return
  end
  if self.destinationChoreo == "wait_open" then
    local finished = self.destinationDoor and self.destinationDoor:isFinished()
    if not self.destinationDoor or finished ~= false then
      assert(self.player and type(self.player.scriptedStep) == "function", "door egress player required")
      -- Both an actual destination door and the explicitly admitted
      -- doorless profile-1/south case use HGSS STEP_DOWN. The egress never
      -- feeds the follower trail: retail teleports the follower onto the
      -- player at the egress end instead of queueing a trail step.
      local ok = self.player:scriptedStep("south", "transition")
      if not ok then
        Errors.raise(
          FieldErrors.MAP_TRANSITION_EGRESS_FAILED,
          "the egress step from the transition anchor resolves no terrain destination",
          { mapId = self.resolution.destinationMap.mapId }
        )
      end
      self.destinationChoreo = "wait_step"
    end
    return
  end
  if self.destinationChoreo == "wait_step" then
    if self.player and self.player.motion == "walking" then
      self.player:updateFixed({})
    end
    if not self.player or self.player.motion ~= "walking" then
      -- Retail MoveToPlayer at the egress end: the follower rejoins hidden
      -- on the committed player tile. Only arrivals with a destination
      -- door teleport; the doorless south step leaves the trail alone.
      if self.destinationDoor ~= nil then
        followerRejoin(self, "egress")
      end
      local animatedDoor = self.destinationDoor and self.destinationDoor:isFinished() ~= nil
      if animatedDoor then
        local sound = self.destinationDoor:close()
        if sound and self.playSound then
          self.playSound(sound)
        end
        self.destinationChoreo = "wait_close"
      else
        self.destinationChoreo = "done"
      end
    end
    return
  end
  if self.destinationChoreo == "wait_close" and self.destinationDoor:isFinished() ~= false then
    self.destinationChoreo = "done"
  end
end

-- Run one choreography step (a begin or an advance). Before the ownership
-- commit, a failure aborts to idle and records the error. After the commit,
-- the same failure propagates as fatal because live state cannot be rolled
-- back safely.
local function runChoreo(self, fn)
  local ok, err = pcall(fn, self)
  if not ok then
    if self.phase == FieldTransition.PHASES.fade_out then
      self:_abort(err)
    else
      restoreOutdoorEnter(self)
    end
    error(err, 0)
  end
end

-- Advance the source stair step by one tick. The transition advances it like
-- a walk, and the HGSS stair sound fires when the movement completes
-- (the retail ROM plays SEQ_SE_DP_KAIDAN2 after the step finishes, before the
-- fade). Stair warps require a player (asserted at the source begin), so one
-- is always bound here.
local function finish(self)
  if self._outdoorEnterDestination ~= nil then
    assert(
      self._outdoorCamera ~= nil and self._outdoorCamera:rawPerspective() == self._outdoorEnterDestination,
      "outdoor reveal must restore the destination angle exactly"
    )
  end
  resetTransient(self)
  self.phase = FieldTransition.PHASES.idle
  self.locked = false
  self.completed = {
    sourceMapId = self.sourceMap.mapId,
    destinationMapId = self.resolution.destinationMap.mapId,
    sourceWarpId = self.sourceWarp.index,
  }
  self.sourceMap, self.sourceWarp, self.resolution, self.prepared = nil, nil, nil, nil
end

-- Shared setup for `start`/`startCoveredSwap`: validate preconditions and
-- reset per-transition state common to both lifecycles. Each caller then
-- sets its own remaining fields (profile vs covered-swap marker) and phase.
local function beginTransition(self, sourceMap, trigger, facing)
  assert(self.phase == FieldTransition.PHASES.idle, "field transition already active")
  assert(sourceMap and trigger and trigger.warp and facing, "transition source, trigger, and facing required")
  resetTransient(self)
  self.sourceMap = sourceMap
  self.sourceWarp = trigger.warp
  self.trigger = trigger
  self.sourceKind = trigger.kind
  self.transitionMode = nil
  self.destinationFacing = trigger.destinationFacing or facing
  self.dynamicWarp = nil
  if self.dynamicWarpSource ~= nil then
    self.dynamicWarp = self.dynamicWarpSource()
  end
  self.facing = facing
  self.resolution = nil
  self.suppression = nil
  self.prepared = nil
  self.error = nil
  self.warpContext = nil
  self.completed = nil
end

-- Invoke the onStart callback once per transition start: this callback runs
-- before ownership changes and can fail coherently like other pre-commit
-- failures. Returns false (after aborting) when the callback failed.
local function runOnStart(self, sourceMap, trigger, facing)
  if not self.onStart then
    return true
  end
  local ok, err = pcall(function()
    self.onStart(sourceMap, trigger, facing)
  end)
  if not ok then
    self:_abort(err)
    return false
  end
  return true
end

-- Begin a transition from a warp trigger record: the classified trigger
-- ({ kind, warp }) from the session's trigger paths, or a plain-fade record
-- ({ warp = warp }) from scripted warps, which carry no classification. The
-- kind is authoritative -- the transition never re-reads the permission grid
-- to classify the warp tile.
-- Door choreography resolves the source door placement, which lives in
-- the source visual: a scene-less active map must realize before the
-- choreography runs. A warm cache realizes synchronously through the
-- loader; otherwise demand is enrolled and the wait below keeps the field
-- locked without starting any fade or movement. Hostless loaders keep the
-- legacy behavior (a loud unresolved-door failure, never a silent fade).
-- A presented composition (waitsForDoorVisual) additionally waits for the
-- source door's live instance when generated roles exist: without it the
-- open would play as a semantic-only timer with sound but no motion
-- (the Violet gym exterior), so the wait holds the field until the
-- presentation attaches instead of clipping through a closed door.
---@return boolean source visual is realized
local function realizeSourceVisual(self)
  local sourceMap = assert(self.sourceMap, "door visual wait requires its source map")
  self._perfWait = nil
  if sourceMap.scene ~= nil or sourceMap.sceneRuntime ~= nil then
    if self.sourceKind == "door" and self.waitsForDoorVisual and self.doorAt ~= nil then
      local ok, door = pcall(self.doorAt, sourceMap, self.sourceWarp.x, self.sourceWarp.z)
      if ok and door ~= nil then
        local entry = door.entry
        local roles = entry ~= nil and entry.roles or nil
        local hasRoles = roles ~= nil and (roles.open ~= nil or roles.close ~= nil)
        if hasRoles and door.instance == nil then
          self._perfWait = "preparation"
          return false
        end
      end
    end
    return true
  end
  local mapId = sourceMap.mapId
  local ok, full = pcall(self.loader.load, self.loader, mapId)
  if ok and type(full) == "table" and (full.scene ~= nil or full.sceneRuntime ~= nil) then
    self.sourceMap = full
    return true
  end
  local host = self.loader.derivedAssets
  if host == nil or type(host.requestField) ~= "function" then
    return true
  end
  local ready, failure = host.requestField(mapId, "required")
  if failure ~= nil then
    self:_abort(failure)
    error(failure, 0)
  end
  if not ready then
    self._perfWait = "compilation"
    return false
  end
  self.sourceMap = assert(self.loader:load(mapId), "realized source visual is required")
  return true
end

local function beginFadeOut(self)
  self.phase = FieldTransition.PHASES.fade_out
  self.locked = true
  self.fadeAlpha = 0
  if self.transitionMode == FieldTransitionProfile.MODE_PANEL then
    if self.onPanel then
      self.onPanel("exit")
    end
  end
  runChoreo(self, beginSourceChoreography)
end

-- Continue a started transition once its profile is selected. The onStart
-- callback, the door source-visual wait, and the source fade-out begin here
-- exactly once, whether the profile was selected synchronously or had to wait
-- for destination metadata.
local function beginProfileChoreography(self)
  local sourceMap = assert(self.sourceMap, "profile choreography requires its source map")
  local trigger = assert(self.trigger, "profile choreography requires its trigger")
  if not runOnStart(self, sourceMap, trigger, self.facing) then
    return
  end
  if self.sourceKind == "door" and not realizeSourceVisual(self) then
    self.phase = FieldTransition.PHASES.await_source_visual
    self.locked = true
    return
  end
  beginFadeOut(self)
end

function FieldTransition:start(sourceMap, trigger, facing)
  beginTransition(self, sourceMap, trigger, facing)
  if not beginProfile(self) then
    return
  end
  beginProfileChoreography(self)
end

-- Begin a covered scripted map swap: the caller (ScriptMapsService) has
-- already required its screen cover to be fully opaque before calling this,
-- so no FieldTransitionFade is created or advanced here -- the
-- source-authored FadeScreen/WaitFade already owns visibility. This still
-- runs destination resolution/preparation/commit through the same
-- `prepare`/`commit` callbacks as an ordinary transition, so map loader
-- protection, player/camera construction, and error handling stay
-- centralized; it skips straight to `load_destination` and finishes at the
-- swap tick instead of running a fade-in phase.
---@param sourceMap RuntimeFieldMap
---@param trigger table<string, unknown> { warp: table<string, unknown> } -- scripted warps carry no trigger classification
---@param facing FieldDirection
function FieldTransition:startCoveredSwap(sourceMap, trigger, facing)
  beginTransition(self, sourceMap, trigger, facing)
  self.profileId = nil
  self.coveredSwap = true
  if not runOnStart(self, sourceMap, trigger, facing) then
    return
  end
  self.locked = true
  self.phase = FieldTransition.PHASES.load_destination
end

-- Release a destination window that was produced under the cover but never
-- adopted into a resolution. The transition owns the stage from production until
-- the swap takes it or this release; teardown mid-stage must not orphan the
-- cell tasks and decoded leases it holds.
function FieldTransition:releaseDestinationStage()
  local stage = self.destinationStage
  self.destinationStage = nil
  if stage ~= nil then
    pcall(stage.release, stage)
  end
end

-- Transfer ownership of the staged destination window to the caller. The
-- resolution adopts it; until this call the transition remains its owner, so a
-- resolution or preparation failure still releases it.
---@return table<string, unknown>?
function FieldTransition:takeDestinationStage()
  local stage = self.destinationStage
  self.destinationStage = nil
  return stage
end

-- The transition-owned stage that describes exactly this destination window, if
-- there is one. The query leaves ownership where it is: the resolution finishes
-- the staged window first and transfers it only once that succeeded.
---@param matrixMemberId integer
---@param anchorX integer
---@param anchorZ integer
---@return table<string, unknown>?
function FieldTransition:destinationStageFor(matrixMemberId, anchorX, anchorZ)
  local stage = self.destinationStage
  if stage == nil or type(stage.matches) ~= "function" then
    return nil
  end
  if not stage:matches(matrixMemberId, anchorX, anchorZ) then
    return nil
  end
  return stage
end

-- Restore a coherent idle state after failed destination preparation. Map
-- ownership remains with the runtime throughout this path.
function FieldTransition:_abort(err)
  self:releaseDestinationStage()
  if self.disposePrepared and (self.resolution or self.prepared) then
    self.disposePrepared(self.resolution, self.prepared)
  end
  if self.onAbort then
    self.onAbort()
  end
  local context
  if self.sourceMap and self.sourceWarp then
    context = {
      sourceMapId = self.sourceMap.mapId,
      sourceWarpId = self.sourceWarp.index,
      destinationMapId = self.sourceWarp.destinationMapId,
      destinationWarpId = self.sourceWarp.destinationWarpId,
    }
  end
  self.phase = FieldTransition.PHASES.idle
  self.locked = false
  resetTransient(self)
  self.completed = nil
  self.suppression = nil
  self.sourceMap, self.sourceWarp, self.resolution, self.prepared = nil, nil, nil, nil
  self.error = err
  self.warpContext = context
end

-- Read-only warp gate projection: the actually pending readiness branch
-- observed on the last tick, or nothing while authored choreography,
-- fades, preview, or hold own the field. Never polls: only the readiness
-- the transition already evaluated.
---@return string? category or nil
---@return string? static context or nil
function FieldTransition:performanceWait()
  if self.phase == FieldTransition.PHASES.idle then
    return nil, nil
  end
  local pending = self._perfWait
  if pending == "compilation" or pending == "preparation" or pending == "assets" then
    return pending, "Field warp"
  end
  return nil, nil
end

-- The preview-owned profile-8 arrival reuses the player's coherent vertical
-- return instead of the generic destination profile motion: the already-staged
-- avatar descends from its ladder offset to the pre-offset destination anchor
-- over the source's sixteen sixty-hertz increments as eight fixed ticks during
-- the reveal blend, then faces south exactly once. An unavailable follower
-- scenario stays a clean no-op at this leaf; a non-profile-8 preview performs
-- no preview-specific vertical movement.
local PREVIEW_RETURN_TICKS = 8

local function beginPreviewArrival(self)
  if self.profileId ~= FieldTransitionProfile.LADDER_DOWN or self.previewArrival ~= nil then
    return
  end
  local preview = self.preview
  if preview == nil or preview:status().stage ~= "blend_out" then
    return
  end
  assert(
    self.player and type(self.player.beginTransitionVerticalReturn) == "function",
    "the preview arrival requires the player vertical return"
  )
  self.player:beginTransitionVerticalReturn(self.destinationAnchorY, PREVIEW_RETURN_TICKS)
  self.previewArrival = "returning"
end

---@return boolean player advanced
local function advancePreviewArrival(self)
  if self.previewArrival ~= "returning" then
    return false
  end
  local advanced = advanceProfileMotion(self)
  if not self.player or self.player.motion ~= "transition" then
    notifyProfileMotionComplete(self, "enter")
    assert(self.player and type(self.player.turn) == "function", "the preview arrival requires the player turn")
    self.player:turn("south")
    self.previewArrival = "done"
    followerRejoin(self, "preview")
  end
  return advanced == true
end

-- The preview may only finish once its blend completed and the profile-8
-- arrival signalled ready. The other profiles have no arrival state.
local function previewArrivalReady(self)
  return self.profileId ~= FieldTransitionProfile.LADDER_DOWN or self.previewArrival == "done"
end

-- Begins the post-commit preview substate: the committed destination is already
-- published, so the completed source out-fade is retired (it could otherwise
-- paint an opaque rectangle above the preview) and the field stays locked. The
-- pure controller owns the cover/hold/fade-out timeline over the held black
-- backdrop -- the field is not revealed through the image alpha. Once the
-- image stops showing, updateSourceFrame hands off to the ordinary fade-in.
local function beginPreview(self, selected)
  self.fade, self.fadeStarted, self.fadeAlpha = nil, false, 0
  self.preview = FieldAreaPreview.new(selected.imageKey, selected.timeSlot)
  self.previewArrival = nil
  self.phase = FieldTransition.PHASES.preview
end

-- Returns true when the tick advanced the choreographed player step, so the
-- session knows to advance the pose clock. The camera and the scene animation
-- clock advance on every locked tick regardless.
function FieldTransition:updateFixed(inputSnapshot)
  if self.phase == FieldTransition.PHASES.idle then
    return false
  end
  if self.phase == FieldTransition.PHASES.preview then
    local preview = assert(self.preview, "an active preview substate owns its controller")
    -- Only a freshly pressed normalized Action during the hold shortens it:
    -- the transition never advances the preview timing here, so a press on the
    -- fade-in/hold edge or a held door Action cannot skip the cover or reveal.
    if inputSnapshot ~= nil and inputSnapshot.actionPressed and preview:status().stage == "hold" then
      preview:skipHold()
    end
    if self.profileId == FieldTransitionProfile.LADDER_DOWN then
      beginPreviewArrival(self)
      return advancePreviewArrival(self)
    end
    return false
  end
  if self.phase == FieldTransition.PHASES.await_destination_environment then
    -- Profile metadata wait: the destination logical closure compiles while the
    -- field stays locked. Readiness selects the profile and begins the start
    -- choreography exactly once; failures abort through the same boundary.
    if beginProfile(self) then
      beginProfileChoreography(self)
    end
    return false
  end
  if self.phase == FieldTransition.PHASES.await_source_visual then
    -- Door-kind wait: the source visual compiles in the background while
    -- the field stays locked. Realization swaps the full source map in,
    -- then the fade begins.
    if not realizeSourceVisual(self) then
      return false
    end
    beginFadeOut(self)
    return false
  end
  if self.phase == FieldTransition.PHASES.fade_out then
    -- The locomotion report reflects the tick-start state: false during the
    -- open wait, true while the ingress step runs.
    local playerAdvanced = self.sourceChoreo ~= nil and self.player ~= nil and self.player.motion == "walking"
    if self.sourceChoreo then
      runChoreo(self, advanceSourceChoreo)
    end
    self.progressTicks = self.progressTicks + 1
    if self.sourceChoreo == "done" and not self.fadeStarted then
      local family = profileFamily(self)
      if family.exitSound and self.playSound then
        self.playSound(family.exitSound)
      end
      startFade(self, "out", family.fadeColor or 0)
    end
    -- HGSS starts fading only after the source door animation and ingress
    -- step finish, keeping both visible before the map swap.
    if not self.fadeStarted then
      self.fadeAlpha = 0
    end
    if self.fadeAlpha == 1 and (not self.sourceChoreo or self.sourceChoreo == "done") then
      self.phase = FieldTransition.PHASES.load_destination
    end
    return playerAdvanced
  end
  if self.phase == FieldTransition.PHASES.load_destination then
    -- Destination artifacts compile under the held cover: pending keeps the
    -- current world, the input lock and the full-black fade while the source
    -- session keeps pumping; only readiness runs resolution and preparation
    -- once, and failures use the existing abort path.
    if not self.destinationStageStarted then
      -- One readiness demand for a destination that cannot change under this
      -- transition: repeating the logical selection, the exit walk, and the
      -- metadata read on every staging tick would redo settled work.
      local ok, requestReady, requestError = pcall(function()
        return self.loader:requestWarp(self.sourceMap, self.sourceWarp, self.dynamicWarp)
      end)
      if not ok then
        return self:_abort(requestReady)
      end
      if requestError ~= nil then
        return self:_abort(requestError)
      end
      if not requestReady then
        self._perfWait = "compilation"
        return false
      end
      -- Stage the destination under the held cover before it is resolved: the
      -- runtime load, and for an outdoor replacement its physical window, then
      -- advance here a bounded number of steps per tick, while the source world
      -- stays valid and visible only as black.
      self.destinationStageStarted = true
      if self.produceDestination ~= nil then
        local started, stageOrError = pcall(function()
          return self.produceDestination(self.sourceMap, self.sourceWarp, self.dynamicWarp)
        end)
        if not started then
          return self:_abort(stageOrError)
        end
        self.destinationStage = stageOrError
      end
    end
    local stage = self.destinationStage
    local destinationPlan = nil
    if stage ~= nil then
      local sliced, slicedReady = pcall(advanceDestinationSlice, self, stage)
      if not sliced then
        return self:_abort(slicedReady)
      end
      if not slicedReady then
        self._perfWait = "assets"
        return false
      end
      -- The transition keeps the finished stage owned through resolution: the
      -- swap takes it when it adopts this destination, and a resolution or
      -- preparation failure still releases it through the abort path. Its plan
      -- is the one authoritative arrival decision for this destination.
      destinationPlan = stage.plan
    end
    local resolveOk, err = pcall(function()
      local result =
        self.resolveDestination(self.loader, self.sourceMap, self.sourceWarp, self.dynamicWarp, destinationPlan)
      self.resolution = result
      -- The source entrance facing is the trigger-time snapshot: the
      -- choreography turns the live player before the swap, so the direction
      -- the source records when the warp triggers (FieldSystem_MapConnection
      -- stores PlayerAvatar_GetFacingDirection) travels with the resolution.
      result.sourceFacing = self.facing
      if result.facing ~= nil then
        -- A saved dynamic destination direction is the facing the source
        -- creates the arrival player with: it becomes the transition's
        -- authoritative destination facing for prepare, commit and the
        -- profile hooks. The destination geometry adjustments below keep
        -- their own authority over the arrival facing.
        self.destinationFacing = result.facing
      end
      if self.profileId == FieldTransitionProfile.HORIZONTAL_STAIRS then
        adjustHorizontalStairDestination(self, result)
      elseif
        self.profileId == FieldTransitionProfile.LADDER or self.profileId == FieldTransitionProfile.LADDER_DOWN
      then
        adjustVerticalDestination(self, result)
      end
      detectDestinationDoor(self)
      -- Door and stair warps never suppress: the player egresses off the anchor
      -- (doors) or lands on the standing stair tile (stairs), so pressing back
      -- re-arms immediately. Generic standing-tile warps keep coordinate
      -- suppression.
      if
        self.sourceKind == "door"
        or self.sourceKind == "directional"
        or self.destinationDoor ~= nil
        or self.sourceKind == "stairs"
      then
        self.suppression = nil
      else
        self.suppression = result.suppression
      end
      self.prepared = self.prepare(result, self.destinationFacing)
    end)
    if not resolveOk then
      return self:_abort(err)
    end
    self._perfWait = nil
    self.phase = FieldTransition.PHASES.swap_map
    return false
  end
  if self.phase == FieldTransition.PHASES.swap_map then
    assert(self.coveredSwap or self.fadeAlpha == 1, "map swap must occur while fully black")
    self.commit(self.resolution, self.destinationFacing, self.prepared)
    if self.coveredSwap then
      -- The source-authored screen cover owns all visibility for this swap:
      -- no ordinary fade-in, no door/profile choreography. Source `FadeScreen`
      -- (the reveal) runs after the script's `Warp` completes, independent of
      -- this transition.
      finish(self)
      return false
    end
    -- Source-selected time-aware area preview: selected only after the one
    -- committed swap, and only for an ordinary non-covered warp. The preview
    -- substate replaces the ordinary enter choreography; the ordinary
    -- fade-in runs after the preview image finishes.
    if self.selectPreview then
      local selected = self.selectPreview(self.sourceMap, self.resolution.destinationMap, self.profileId)
      if selected ~= nil then
        -- The preview replaces the destination enter routine. A ladder-up
        -- placement has no preview-owned vertical return, so collapse its
        -- off-floor placement back onto the anchor before the reveal.
        if
          self.profileId == FieldTransitionProfile.LADDER
          and self.player ~= nil
          and self.destinationAnchorY ~= nil
        then
          self.player.worldY = self.destinationAnchorY
          if self.player.previousWorldY ~= nil then
            self.player.previousWorldY = self.destinationAnchorY
          end
        end
        beginPreview(self, selected)
        return false
      end
    end
    if self.transitionMode ~= FieldTransitionProfile.MODE_PANEL then
      -- Ordinary warp arrivals rejoin hidden on the player tile until the
      -- first trail step (retail MoveToPlayer + HideUntilStep): the commit
      -- cleared the partner before the reinstall, so the latch carries the
      -- hide to the map-entry publish. Panel arrivals rejoin at their spin
      -- end and preview arrivals at their completion instead, exactly once.
      followerRejoin(self, "warp")
    end
    if self.transitionMode == FieldTransitionProfile.MODE_PANEL then
      if self.onPanel then
        self.onPanel("enter")
      end
      beginPanelArrivalSpin(self)
    elseif self.profileId then
      invokeProfile(self, "enter")
      local family = profileFamily(self)
      if family.adjustment and self.cameraAdjust then
        local camera = self.cameraAdjust(self.profileId, family.adjustment, self.player)
        if self.profileId == 5 then
          beginOutdoorEnter(self, camera)
        end
      end
      if beginProfileMotion(self, "enter") then
        self.destinationChoreo = "profile_motion"
      end
      startFade(self, "in", family.fadeColor or 0)
    else
      startFade(self, "in", 0)
    end
    if self.destinationChoreo == nil and (self.destinationDoor ~= nil or needsDoorlessDoorEnterStep(self)) then
      runChoreo(self, beginDestinationChoreography)
      -- Start the destination choreography on the swap tick: an animated door
      -- holds in wait_open, a static one (nothing to wait for) steps at once.
      runChoreo(self, advanceDestinationChoreo)
    end
    self.progressTicks = 0
    self.phase = FieldTransition.PHASES.fade_in
    return false
  end
  if self.phase == FieldTransition.PHASES.fade_in or self.phase == FieldTransition.PHASES.choreo_hold then
    local playerAdvanced = self.destinationChoreo ~= nil
      and self.player ~= nil
      and (self.player.motion == "walking" or self.player.motion == "transition")
    if self.destinationChoreo then
      runChoreo(self, advanceDestinationChoreo)
    end
    if self.phase == FieldTransition.PHASES.fade_in then
      if self.fade and self.fade:status().completed then
        if not self.destinationChoreo or self.destinationChoreo == "done" then
          finish(self)
        else
          -- The egress/close choreography outlives the fade-in: hold black
          -- (fadeAlpha stays 0, input stays locked) in the choreo_hold phase
          -- until the choreography finishes.
          self.phase = FieldTransition.PHASES.choreo_hold
        end
      end
    elseif self.destinationChoreo == "done" then
      finish(self)
    end
    return playerAdvanced
  end
  assert(false, "unknown field transition phase")
end

-- Advances the transition fade by exactly one source frame. Field simulation
-- calls updateFixed separately, and FieldRuntime composes the source-frame
-- order after each fixed field tick. The outdoor angle choreography steps on
-- the same clock: one fade-advancing frame carries at most one camera step.
function FieldTransition:updateSourceFrame()
  if self.phase == FieldTransition.PHASES.idle then
    return false
  end
  if self.phase == FieldTransition.PHASES.preview then
    local preview = assert(self.preview, "an active preview substate owns its controller")
    preview:updateSourceFrame()
    if preview:isComplete() and previewArrivalReady(self) then
      if self.profileId ~= nil and self.previewArrival ~= "done" then
        notifyProfileMotionComplete(self, "enter")
      end
      if self.previewArrival ~= "done" then
        -- Non-profile-8 previews have no preview-owned arrival step, so the
        -- completion itself rejoins: the preview uniformly replaces the
        -- enter choreography, and the follower arrives hidden like retail
        -- HideUntilStep. Profile-8 already rejoined at its arrival end.
        followerRejoin(self, "preview")
      end
      -- The image has stopped showing over the held black backdrop. Only now
      -- does the field fade in, through the ordinary fade-in phase; advance
      -- the new fade once so this same tick already presents it covered
      -- (the ordinary swap path advances its fade on the swap tick too).
      self.preview = nil
      self.previewArrival = nil
      startFade(self, "in", 0)
      advanceFade(self)
      self.progressTicks = 0
      self.phase = FieldTransition.PHASES.fade_in
    end
    return true
  end
  if self.fadeStarted and self.fade and not self.fade:status().completed then
    advanceFade(self)
    stepOutdoorCamera(self)
    return true
  end
  return false
end

function FieldTransition:consumeCompleted()
  local completed = self.completed
  self.completed = nil
  return completed
end

return FieldTransition
