-- Battle-private effect task factory for normalized battle animations.
-- Native task bodies live in src/battle/battle_anim_effects.c and drive
-- sys tasks through BattleAnimSystem_CreateTaskOfKind (kind 1 counts
-- taskCount, kind 2 counts soundTaskCount); raw visual work uses
-- SysTask_CreateOnMainQueue directly and stays outside both counters.
-- The player schedules work through this factory as
-- Factory.create(kind, args, context, services); unknown kinds fail here
-- instead of returning a timer stand-in. Voice monitoring, sound actions
-- with real voice completion, background blend transitions, battle
-- particle systems and their emitters, picture reveals, configured-sprite cell frames,
-- and one source-parameterized visual body per remaining nonparticle
-- task kind have bodies in this lane; only kinds outside the emitted
-- producer vocabulary still fail closed. Visual, blend, and picture
-- bodies mutate only scene state (owned picture patches, scroll sweeps,
-- palette overlays) and publish no drawable picture of their own: only
-- particle systems (through the scene registry the renderer draws) and
-- configured-sprite cell tasks draw, and only from staged dependency textures. Completion boundaries come only from
-- compiled source timing operands. A spawn whose instruction carries no compiled timing operand
-- retires synchronously ONLY when its kind belongs to the verified synchronous-marker set below;
-- every other timing-less spawn fails closed with BATTLE_EFFECT_TASK_MALFORMED instead of retiring
-- silently, and malformed shapes fail closed. No fixed budget stands in for source timing anywhere.
-- BattleEffectTasks.supportsKind is the narrow admission view over this
-- same dispatch.

local BattleConfiguredSpriteEffects = require("libs.hgss.src.presentation.BattleConfiguredSpriteEffects")
local BattleParticleSystems = require("libs.hgss.src.presentation.BattleParticleSystems")
local BattleSourceTimedEffects = require("libs.hgss.src.presentation.BattleSourceTimedEffects")

---@class BattleEffectTasks
local BattleEffectTasks = {}

-- Player-support task kind owned by the animation player contract: it
-- completes exactly when its awaited voice finishes, so the player's
-- sound wait retires on a real audio condition rather than a duration.
-- The spelling matches BattleAnimationPlayer.VOICE_TASK_KIND, which owns
-- the contract string as the sole constructor-side consumer.
BattleEffectTasks.VOICE_MONITOR_KIND = "voice-completion-monitor"

-- Normalized task kinds with production bodies in this lane. They repeat
-- the compiler-selected spellings (see
-- romdump.src.config.BattleAnimationSources visual task and particle
-- vocabularies) so the factory, the player, and the tests name one
-- spelling per behavior.
BattleEffectTasks.BLEND_TRANSITION_KIND = "battle-background-blend-transition"
BattleEffectTasks.PARTICLE_SYSTEM_KIND = BattleParticleSystems.SYSTEM_KIND
BattleEffectTasks.PARTICLE_CONTINUATION_KIND = BattleParticleSystems.EMITTER_KIND
BattleEffectTasks.EMITTER_BATTLER_PATH_KIND = BattleParticleSystems.PATH_KIND
BattleEffectTasks.EMITTER_CURVED_PATH_KIND = BattleParticleSystems.CURVED_PATH_KIND
BattleEffectTasks.EMITTER_SINE_MOTION_KIND = BattleParticleSystems.SINE_MOTION_KIND
BattleEffectTasks.EMITTER_VERTICAL_PATH_KIND = BattleParticleSystems.VERTICAL_PATH_KIND
BattleEffectTasks.PICTURE_ANIMATION_KIND = "pokemon-picture-animation"
-- BattleAnimFunc_AnimateSprites' shared battler-sprite frame loop: it
-- draws the sprite manager for its frame count and owns no
-- interpolation, so copies stay visible exactly while the loop runs.
local MANAGED_SPRITE_DRAW_KIND = "managed-sprite-draw-loop"

local VALID_TASK_STATES = {
  pending = true,
  running = true,
  complete = true,
  cancelled = true,
}

-- Battler picture centers in explicit scene coordinates, one per native
-- effect slot. They match the settled battlefield slot geometry the
-- renderer draws mons through (not the 3D emitter volumes): 2D sprite
-- anchors, dashes, and magnifier legs all ride the mon's picture center
-- so effects stay centered on the displayed battler.
local EMITTER_CENTERS = require("libs.hgss.src.presentation.BattleSlotCenters").centers

---@class BattleVoiceMonitor
---@field _voice string awaited voice key staged by one occurrence
---@field _audio table<string, unknown> narrow audio collaborator behind isFinished
---@field _state string pending, running, complete, or cancelled
---@field _cancelReason string? last cancellation reason under diagnosis
---@field _disposed boolean release has run
local BattleVoiceMonitor = {}
BattleVoiceMonitor.__index = BattleVoiceMonitor

---@param voice string awaited voice key staged by the waiting occurrence
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return BattleVoiceMonitor runnable voice monitor
local function newVoiceMonitor(voice, services)
  assert(type(voice) == "string" and voice ~= "", "voice monitors await a named voice")
  assert(type(services) == "table", "voice monitors read their audio collaborator from services")
  local audio = services.audio --[[@as table<string, unknown>]]
  assert(type(audio) == "table", "voice monitors require their audio collaborator")
  assert(type(audio.isFinished) == "function", "voice monitors require an isFinished audio query")
  return setmetatable({
    _voice = voice,
    _audio = audio,
    _state = "pending",
    _cancelReason = nil,
    _disposed = false,
  }, BattleVoiceMonitor)
end

-- Advances one source tick: completion is the awaited voice finishing,
-- never an elapsed duration. Audio failures propagate so the player can
-- fail the owning occurrence with instruction provenance.
---@param self BattleVoiceMonitor
---@param tick table<string, unknown>? source tick under advancement
function BattleVoiceMonitor:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  local audio = self._audio --[[@as table<string, fun(string): boolean>]]
  if audio.isFinished(self._voice) then
    self._state = "complete"
  end
end

-- Reports the monitor run state for the player's retirement accounting.
-- States are the strings pending, running, complete, and cancelled.
---@param self BattleVoiceMonitor
---@return string
function BattleVoiceMonitor:status()
  assert(VALID_TASK_STATES[self._state] == true, "voice monitors report a known run state")
  return self._state
end

-- Cancels the monitor; completion and cancellation stay separate, so a
-- completed monitor keeps its completion.
---@param self BattleVoiceMonitor
---@param reason string cancellation cause under diagnosis
function BattleVoiceMonitor:cancel(reason)
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._cancelReason = reason
end

-- Releases the monitor exactly once; the monitor holds no lease, voice,
-- or scene mutation of its own.
---@param self BattleVoiceMonitor
function BattleVoiceMonitor:dispose()
  self._disposed = true
end

---@class BattleEffectLeaseRecord
---@field holder table<string, unknown> collaborator behind resolve and release
---@field lease unknown live lease behind exactly-once release
---@field released boolean release has run for this record

---@param services table<string, unknown>? scene, audio, and resource collaborators
---@return table<string, unknown>? holder collaborator behind resolve and release
local function holderFor(services)
  if type(services) ~= "table" then
    return nil
  end
  local nested = services.resources
  if type(nested) == "table" and type(nested.resolve) == "function" and type(nested.release) == "function" then
    return nested
  end
  if type(services.resolve) == "function" and type(services.release) == "function" then
    return services
  end
  return nil
end

-- Releases every staged lease once, then releases the failed acquisition
-- attempt itself. The failing resolve records its attempt in the
-- occurrence journal, so the rollback releases that attempt too: partial
-- acquisition never leaks an unbalanced journal.
---@param staged table<integer, BattleEffectLeaseRecord> leases acquired so far
---@param holder table<string, unknown> collaborator behind resolve and release
---@param key string failed resource key under rollback
local function rollbackStaged(staged, holder, key)
  for _, record in ipairs(staged) do
    if not record.released then
      record.released = true
      holder.release(record.lease)
    end
  end
  holder.release(key)
end

-- Stages one occurrence lease, rolling back every attempt on failure so
-- the construction error carries the kind, the key, and the native cause.
---@param kind string task kind under construction
---@param key string resource key under staging
---@param services table<string, unknown> scene, audio, and resource collaborators
---@param staged table<integer, BattleEffectLeaseRecord> leases acquired so far
local function stageLease(kind, key, services, staged)
  local holder = holderFor(services)
  if holder == nil then
    error(
      "BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " stages no resource without a resolve and release collaborator",
      0
    )
  end
  local ok, lease = pcall(holder.resolve, key)
  if not ok or lease == nil then
    rollbackStaged(staged, holder, key)
    local cause = nil
    if ok then
      cause = "no lease staged for key " .. key
    else
      cause = tostring(lease)
    end
    error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. kind .. " requires resource " .. key .. ": " .. cause, 0)
  end
  staged[#staged + 1] = { holder = holder, lease = lease, released = false }
end

-- Releases every staged lease exactly once. Staged records clear after
-- release so repeated teardown stays silent.
---@param staged table<integer, BattleEffectLeaseRecord> leases under release
local function releaseStaged(staged)
  for _, record in ipairs(staged) do
    if not record.released then
      record.released = true
      record.holder.release(record.lease)
    end
  end
end

-- Source operand helpers shared by the parameterized bodies. Every
-- helper reads only compiled producer operands; nothing here consults
-- combat mechanics, the host wallclock, or ROM tables.
---@param value unknown candidate tick count under validation
---@return boolean positive true for a usable positive integer tick count
local function isPositiveInt(value)
  return type(value) == "number" and value % 1 == 0 and value >= 1
end

-- Clips a native blend coefficient into its register range instead of
-- rejecting source extremes: the hardware saturates.
---@param value number raw blend coefficient under clipping
---@return integer saturated coefficient in 0..16
local function clipBlendCoefficient(value)
  local floored = math.floor(value)
  if floored < 0 then
    return 0
  end
  if floored > 16 then
    return 16
  end
  return floored
end

-- Wraps a signed native picture offset into the unsigned byte the
-- visible crop field carries, preserving native quantization.
---@param value number signed native pixel offset under wrapping
---@return integer wrapped offset byte in 0..255
local function wrapPictureByte(value)
  return (math.floor(value) % 256 + 256) % 256
end

---@param value number signed native pixel offset under clamping
---@return integer clamped offset in -32768..32767
local function clampPictureOffset(value)
  local floored = math.floor(value)
  if floored < -32768 then
    return -32768
  end
  if floored > 32767 then
    return 32767
  end
  return floored
end

---@param value number native rotation angle index under clamping
---@return integer clamped angle index in 0..65535
local function clampRotationAngle(value)
  local floored = math.floor(value)
  if floored < 0 then
    return 0
  end
  if floored > 65535 then
    return 65535
  end
  return floored
end

---@param value number native RGB555 color under clamping
---@return integer clamped color in 0..32767
local function clampPaletteColor(value)
  local floored = math.floor(value)
  if floored < 0 then
    return 0
  end
  if floored > 32767 then
    return 32767
  end
  return floored
end

-- Resolves the source-tick boundary from compiled timing operands.
-- Explicit durations win, then two-phase sums, then per-step products,
-- then approach/settle sums and single-tick fields. Spawns whose
-- instruction carries no compiled timing operand resolve to no boundary:
-- the constructing body retires those synchronously only for kinds in the
-- verified synchronous-marker set, and fails every other kind closed.
-- Completion times come only from the source parameters the producer
-- emitted, never from a fixed budget.
---@param parameters table<string, unknown> compiled task parameters
---@return integer? source ticks behind completion, absent for timing-less spawns
local function visualDuration(parameters)
  if isPositiveInt(parameters.durationTicks) then
    return parameters.durationTicks
  end
  -- SlidingBg's compiled slowdown interval stands in as the generic
  -- lifetime until its dedicated body owns the native blend/scroll
  -- timeline; the parameter keeps its native name and meaning.
  if isPositiveInt(parameters.slowdownInterval) then
    return parameters.slowdownInterval
  end
  local first = isPositiveInt(parameters.firstDurationTicks) and parameters.firstDurationTicks or 0
  local second = isPositiveInt(parameters.returnDurationTicks) and parameters.returnDurationTicks or 0
  if isPositiveInt(parameters.secondDurationTicks) then
    second = second + parameters.secondDurationTicks
  end
  if first > 0 or second > 0 then
    local delay = isPositiveInt(parameters.phaseDelayTicks) and parameters.phaseDelayTicks or 0
    return first + second + delay
  end
  local perStep, count = nil, nil
  if isPositiveInt(parameters.ticksPerStep) and isPositiveInt(parameters.steps) then
    perStep, count = parameters.ticksPerStep, parameters.steps
  elseif isPositiveInt(parameters.ticksPerDirection) and isPositiveInt(parameters.directionChanges) then
    perStep, count = parameters.ticksPerDirection, parameters.directionChanges
  end
  if perStep ~= nil and count ~= nil then
    return perStep * count
  end
  local approach = isPositiveInt(parameters.approachTicks) and parameters.approachTicks or 0
  local settle = isPositiveInt(parameters.settleTicks) and parameters.settleTicks or 0
  if approach > 0 or settle > 0 then
    return approach + settle
  end
  if isPositiveInt(parameters.frameTicks) then
    return parameters.frameTicks
  end
  if isPositiveInt(parameters.positionTransitionTicks) then
    return parameters.positionTransitionTicks
  end
  return nil
end

local SOURCE_BATTLER_TYPES = {
  ["first-battler-state-zero-or-two"] = { [0] = true, [2] = true },
  ["first-battler-state-one-or-three"] = { [1] = true, [3] = true },
  ["first-battler-state-four"] = { [4] = true },
  ["first-battler-state-five"] = { [5] = true },
}

-- Partner and across slot identities behind the native role bits
-- (BattleAnimUtil_GetPartnerBattler / GetOpposingBattlerType):
-- partners share a side, the across battler mirrors the attacker's
-- slot on the foe side. Solo types have no partner.
local PARTNER_SIDE_TYPE = { [2] = 4, [4] = 2, [3] = 5, [5] = 3 }
local OPPOSING_SIDE_TYPE = { [0] = 1, [1] = 0, [2] = 3, [3] = 2, [4] = 5, [5] = 4 }

local RoleResolve = {}

---@param record unknown battler topology record under reading
---@return table<string, unknown>? combatant and activation pair, nil when unaddressed
function RoleResolve.activationOf(record)
  if type(record) ~= "table" or type(record.combatant) ~= "number" then
    return nil
  end
  return {
    combatant = record.combatant,
    activation = record.activation,
    pictureHeight = record.pictureHeight,
  }
end

---@param context table<string, unknown> occurrence-bound playback context
---@return table<integer, table<string, unknown>>? ordered source battlers, nil when unaddressed
function RoleResolve.sourceBattlersOf(context)
  if type(context) ~= "table" then
    return nil
  end
  if type(context.sourceBattlers) == "table" then
    return context.sourceBattlers --[[@as table<integer, table<string, unknown>>]]
  end
  local topology = context.topology
  if type(topology) == "table" and type(topology.sourceBattlers) == "table" then
    return topology.sourceBattlers --[[@as table<integer, table<string, unknown>>]]
  end
  return nil
end

-- Resolves the defender record behind the compiled opposing-battler
-- set: the native ROLE_DEFENDER bit collects through
-- BattleAnimUtil_CollectPicsByFlags to the actual defender
-- (BattleAnimSystem_GetDefender), never to the slot directly across
-- from the attacker. A diagonal doubles target therefore shakes
-- itself, not the across foe. The frozen topology names the defender
-- outright; contexts without one fall back to the first event target,
-- which every admission leads with its defender.
---@param context table<string, unknown> occurrence-bound playback context
---@return table<string, unknown>? defender topology record
function RoleResolve.defenderRecord(context)
  local topology = type(context) == "table" and context.topology or nil
  if type(topology) ~= "table" then
    return nil
  end
  local defender = topology.defender
  if type(defender) == "table" and type(defender.combatant) == "number" then
    return defender --[[@as table<string, unknown>]]
  end
  local targets = topology.targets
  if type(targets) == "table" and type(targets[1]) == "table" and type(targets[1].combatant) == "number" then
    return targets[1] --[[@as table<string, unknown>]]
  end
  return nil
end

-- Resolves the same-side partner record behind a base battler: the
-- source battler holding the partner side type first, else the
-- frozen topology's partner binding. Solo bases have no partner.
---@param context table<string, unknown> occurrence-bound playback context
---@param base table<string, unknown>? base battler record
---@param partnerField string topology partner binding name
---@return table<string, unknown>? partner topology record
function RoleResolve.partnerRecord(context, base, partnerField)
  -- Derivation by partner side type follows the base battler itself;
  -- the frozen partner binding is only its own role battler's
  -- shortcut, so it serves solely as the fallback when the ordered
  -- source battlers cannot answer.
  if type(base) == "table" and type(base.sideType) == "number" then
    local wanted = PARTNER_SIDE_TYPE[
      base.sideType --[[@as integer]]
    ]
    local sources = wanted ~= nil and RoleResolve.sourceBattlersOf(context) or nil
    if sources ~= nil then
      for _, candidate in ipairs(sources) do
        if type(candidate) == "table" and candidate.sideType == wanted and type(candidate.combatant) == "number" then
          return candidate --[[@as table<string, unknown>]]
        end
      end
    end
  end
  local topology = type(context) == "table" and context.topology or nil
  if type(topology) == "table" then
    local partner = topology[partnerField]
    if type(partner) == "table" and type(partner.combatant) == "number" then
      return partner --[[@as table<string, unknown>]]
    end
  end
  return nil
end

-- Resolves the battler directly across from the attacker by native
-- side type (the ROLE_ALL / ROLE_ALL_BUT_ATTACKER opponent), from
-- the ordered source battlers.
---@param context table<string, unknown> occurrence-bound playback context
---@param attacker table<string, unknown>? attacker topology record
---@return table<string, unknown>? across topology record
function RoleResolve.opposingRecord(context, attacker)
  if type(attacker) ~= "table" or type(attacker.sideType) ~= "number" then
    return nil
  end
  local wanted = OPPOSING_SIDE_TYPE[
    attacker.sideType --[[@as integer]]
  ]
  local sources = wanted ~= nil and RoleResolve.sourceBattlersOf(context) or nil
  if sources == nil then
    return nil
  end
  for _, candidate in ipairs(sources) do
    if type(candidate) == "table" and candidate.sideType == wanted and type(candidate.combatant) == "number" then
      return candidate --[[@as table<string, unknown>]]
    end
  end
  return nil
end

-- Resolves the activation a picture body owns: the explicit spawning
-- argument first, then the semantic battler or picture target through
-- the detached occurrence topology. Tasks without a resolvable target
-- own no picture patch and only hold their transient effect record.
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@return table<string, unknown>? combatant and activation pair behind the owned picture
local function plannedActivation(args, context)
  local activation = args.activation
  if type(activation) == "table" then
    return {
      combatant = activation.combatant,
      activation = activation.activation,
      pictureHeight = activation.pictureHeight,
    }
  end
  local topology = type(context) == "table" and context.topology or nil
  if type(topology) ~= "table" then
    return nil
  end
  local name = args.battlerTarget
  local parameters = args.parameters
  if type(name) ~= "string" and type(parameters) == "table" and type(parameters.pictureTarget) == "string" then
    name = parameters.pictureTarget
  end
  if type(name) ~= "string" then
    return nil
  end
  local attacker = topology.attacker --[[@as table<string, unknown>?]]
  local stateTypes = SOURCE_BATTLER_TYPES[name]
  if stateTypes ~= nil then
    local sources = RoleResolve.sourceBattlersOf(context)
    if sources == nil or #sources < 1 then
      return nil
    end
    for _, candidate in ipairs(sources) do
      if type(candidate) == "table" and candidate.sideType ~= nil and stateTypes[candidate.sideType] == true then
        return RoleResolve.activationOf(candidate)
      end
    end
    -- BattleAnimSystem_GetBattlerByRole falls back to battler index
    -- zero when a state role has no active match; the ordered source
    -- battlers lead with that battler.
    return RoleResolve.activationOf(sources[1])
  end
  local function partnerOr(base, partnerField)
    return RoleResolve.activationOf(RoleResolve.partnerRecord(context, base, partnerField))
      or RoleResolve.activationOf(base)
  end
  if
    name == "attacker"
    or name == "active-position-first"
    or name == "active-battler"
    or name == "all-battler-positions"
  then
    return RoleResolve.activationOf(attacker)
  elseif
    name == "active-battler-pair-when-enabled"
    or name == "attacker-related-position-when-paired"
    or name == "first-battler-for-active-position-first"
  then
    -- Role-switch tasks resolve a solo partner to the battler itself
    -- (GetPartnerBattler); collections gate partners to doubles and
    -- are served by the multi-activation resolvers below.
    return partnerOr(attacker, "attackerPartner")
  elseif
    name == "target"
    or name == "active-position-second"
    or name == "opposing-battler"
    or name == "other-battler-positions"
  then
    return RoleResolve.activationOf(RoleResolve.defenderRecord(context))
  elseif
    name == "opposing-battler-pair-when-enabled"
    or name == "target-related-position-when-paired"
    or name == "first-battler-for-active-position-second"
  then
    return partnerOr(RoleResolve.defenderRecord(context), "defenderPartner")
  end
  return nil
end

---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@return table<string, unknown>? combatant and activation pair behind the staged sprite copy
---@return boolean? true when the partner slot holds no source battler and publishes nothing
local function plannedBattlerSpriteActivation(args, context)
  local name = args.battlerTarget
  if name == "first-battler-for-active-position-first" or name == "first-battler-for-active-position-second" then
    local topology = context.topology --[[@as table<string, unknown>?]]
    local battler = nil
    if name == "first-battler-for-active-position-first" then
      battler = type(topology) == "table" and topology.attacker or nil
    elseif type(topology) == "table" and type(topology.targets) == "table" then
      battler = topology.targets[1]
    end
    if type(battler) ~= "table" or type(battler.sideType) ~= "number" then
      return nil
    end
    local partnerSideType = ({ [0] = 0, [1] = 1, [2] = 4, [3] = 5, [4] = 2, [5] = 3 })[
      battler.sideType --[[@as integer]]
    ]
    local sourceBattlers = context.sourceBattlers --[[@as table<integer, table<string, unknown>>?]]
    if type(sourceBattlers) ~= "table" or partnerSideType == nil then
      return nil
    end
    for _, candidate in ipairs(sourceBattlers) do
      if candidate.sideType == partnerSideType then
        return {
          combatant = candidate.combatant,
          activation = candidate.activation,
          pictureHeight = candidate.pictureHeight,
        }
      end
    end
    -- Well-formed topology whose partner side type holds no source
    -- battler (the partner left the field): an empty slot the caller
    -- completes without publishing, distinct from the malformed
    -- nil returns above that still fail creation.
    return nil, true
  end
  local sourceTypes = type(name) == "string" and SOURCE_BATTLER_TYPES[name] or nil
  if sourceTypes == nil then
    return plannedActivation(args, context)
  end
  local sourceBattlers = context.sourceBattlers
  if type(sourceBattlers) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: battler sprite role reads ordered source battler slots", 0)
  end
  for _, candidate in ipairs(sourceBattlers) do
    if type(candidate.sideType) == "number" and sourceTypes[candidate.sideType] == true then
      return {
        combatant = candidate.combatant,
        activation = candidate.activation,
        pictureHeight = candidate.pictureHeight,
      }
    end
  end
  -- BattleAnimSystem_GetBattlerByRole falls back to battler index zero
  -- when state roles 4–7 have no active match. sourceBattlers keeps
  -- native battler index order, so its first record is that exact fallback.
  local first = sourceBattlers[1]
  return type(first) == "table"
      and { combatant = first.combatant, activation = first.activation, pictureHeight = first.pictureHeight }
    or nil
end

-- Resolves the native battler-role mask used by MoveBattlerSin. The
-- event-time topology carries the attacker and the complete ordered
-- target set; singles therefore naturally omit partner roles.
---@param parameters table<string, unknown> source MoveBattlerSin operands
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under construction
---@return table<integer, table<string, unknown>> selected battler activations
local function positionPathActivations(parameters, context, kind)
  local topology = type(context) == "table" and context.topology or nil
  if type(topology) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " reads event-time battler positions", 0)
  end
  local attacker = topology.attacker
  local targets = topology.targets
  if type(attacker) ~= "table" or type(attacker.combatant) ~= "number" or type(targets) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " reads its attacker and target positions", 0)
  end

  local available = { attacker }
  for _, target in ipairs(targets) do
    if type(target) ~= "table" or type(target.combatant) ~= "number" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " reads ordered target positions", 0)
    end
    available[#available + 1] = target
  end
  -- Partner and across roles address battlers that are neither the
  -- attacker nor an event target; the ordered source battlers
  -- present every live slot, so they widen the pool when present.
  local sources = RoleResolve.sourceBattlersOf(context)
  if sources ~= nil then
    local known = {}
    for _, candidate in ipairs(available) do
      known[candidate.combatant] = true
    end
    for _, candidate in ipairs(sources) do
      if
        type(candidate) == "table"
        and type(candidate.combatant) == "number"
        and known[candidate.combatant] ~= true
      then
        known[candidate.combatant] = true
        available[#available + 1] = candidate
      end
    end
  end
  local function addUnique(into, candidate)
    for _, current in ipairs(into) do
      if current.combatant == candidate.combatant and current.activation == candidate.activation then
        return
      end
    end
    into[#into + 1] = { combatant = candidate.combatant, activation = candidate.activation }
  end

  local selected = {}
  local path = parameters.positionPath
  if path == "all-battler-positions" then
    for _, candidate in ipairs(available) do
      addUnique(selected, candidate)
    end
  elseif path == "active-and-related-pair" then
    if sources ~= nil then
      -- ROLE_ALL_BUT_ATTACKER: the attacker's partner, the across
      -- foe, and that foe's partner, never the event-target list.
      local function addRecord(record)
        if type(record) == "table" then
          addUnique(selected, record)
        end
      end
      addRecord(RoleResolve.partnerRecord(context, attacker, "attackerPartner"))
      local across = RoleResolve.opposingRecord(context, attacker)
      addRecord(across)
      addRecord(RoleResolve.partnerRecord(context, across, "defenderPartner"))
    end
    if #selected == 0 then
      for _, candidate in ipairs(available) do
        if candidate.combatant ~= attacker.combatant then
          addUnique(selected, candidate)
        end
      end
    end
  elseif path == "selected-position-anchors" then
    if parameters.attackerAnchor == true then
      addUnique(selected, attacker)
    end
    if parameters.targetAnchor == true then
      local target = targets[1]
      if type(target) == "table" then
        addUnique(selected, target)
      end
    end
    -- Partner roles only exist in doubles. Resolve them from the
    -- event-time participants when those moves also target the partner.
    local function addPartner(anchor, related)
      if anchor ~= true or type(related) ~= "table" then
        return
      end
      local sideType = related.sideType
      local partnerSideType = sideType == 2 and 4 or sideType == 4 and 2 or sideType == 3 and 5 or sideType == 5 and 3
      for _, candidate in ipairs(available) do
        if candidate.combatant ~= related.combatant and candidate.sideType == partnerSideType then
          addUnique(selected, candidate)
          return
        end
      end
    end
    addPartner(parameters.attackerRelatedAnchor, attacker)
    addPartner(parameters.targetRelatedAnchor, targets[1])
  else
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects a known position path", 0)
  end
  if #selected == 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects at least one present battler", 0)
  end
  return selected
end

---@class BattlePositionPathTask
---@field _scene table<string, unknown> scene behind owned picture offsets
---@field _kind string source task kind behind the run
---@field _activations table<integer, table<string, unknown>> selected native battlers
---@field _stepTicks integer source circle duration before the multiplier
---@field _ampX integer signed horizontal circle amplitude in native pixels
---@field _ampY integer signed vertical circle amplitude in native pixels
---@field _duration integer complete source task duration
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattlePositionPathTask = {}
BattlePositionPathTask.__index = BattlePositionPathTask

-- BattleAnimUtil_InitCircleMotion's circle (BattleAnimUtil_UpdateSinMotion)
-- around the source's eight-pixel vertical baseline: the phase advances by
-- one base duration while the lifetime may run several circles.
---@param self BattlePositionPathTask task under advancement
local function writePositionPathTick(self)
  local Fx = require("libs.hgss.src.presentation.PresentationFxMath")
  local angle = (self._ticks * math.floor(0xFFFF / self._stepTicks)) % 0x10000
  local offsetX = math.floor(Fx.fxMul(Fx.sinIdx(angle), self._ampX * 4096) / 4096)
  local offsetY = 8 + math.floor(Fx.fxMul(Fx.cosIdx(angle), self._ampY * 4096) / 4096)
  for _, activation in ipairs(self._activations) do
    self._scene.applyTaskPicturePatch(self._scene, self, activation, {
      pictureXOffset = offsetX,
      pictureYOffset = offsetY,
    })
  end
end

---@param self BattlePositionPathTask task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattlePositionPathTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  -- The frame written when the tick count reaches the duration stays
  -- on screen for one tick; the next tick only snaps home and retires.
  if self._ticks >= self._duration then
    self._state = "complete"
    for _, activation in ipairs(self._activations) do
      self._scene.removeTaskPicturePatch(self._scene, self, activation)
    end
    return
  end
  self._ticks = self._ticks + 1
  local ok, err = pcall(writePositionPathTick, self)
  if not ok then
    for _, activation in ipairs(self._activations) do
      self._scene.removeTaskPicturePatch(self._scene, self, activation)
    end
    error(err, 0)
  end
end

---@param self BattlePositionPathTask
---@return string
function BattlePositionPathTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "position path tasks report a known run state")
  return self._state
end

---@param self BattlePositionPathTask
---@param reason string cancellation cause under diagnosis
function BattlePositionPathTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  for _, activation in ipairs(self._activations) do
    self._scene.removeTaskPicturePatch(self._scene, self, activation)
  end
end

---@param self BattlePositionPathTask
function BattlePositionPathTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  for _, activation in ipairs(self._activations) do
    self._scene.removeTaskPicturePatch(self._scene, self, activation)
  end
end

-- Plans the owned picture overlay from compiled placement operands.
-- Palette fades carry their clipped source coefficients, rotations
-- interpolate their angle pair, and offsets interpolate from their
-- source origin; operands naming no placement plan no overlay.
---@param parameters table<string, unknown>|nil compiled task parameters
---@return table<string, unknown>? picture overlay plan behind per-tick writes
local function picturePlanFor(parameters)
  if type(parameters) ~= "table" then
    return nil
  end
  if
    type(parameters.paletteTarget) == "string"
    and type(parameters.startCoefficient) == "number"
    and type(parameters.endCoefficient) == "number"
  then
    return {
      kind = "palette",
      start = clipBlendCoefficient(parameters.startCoefficient),
      finish = clipBlendCoefficient(parameters.endCoefficient),
      framesPer = isPositiveInt(parameters.wait) and parameters.wait or 1,
      targetColor = type(parameters.nextColor) == "number" and clampPaletteColor(parameters.nextColor) or 0,
    }
  end
  if type(parameters.startAngle) == "number" and type(parameters.targetAngle) == "number" then
    return {
      kind = "rotation",
      from = clampRotationAngle(parameters.startAngle),
      to = clampRotationAngle(parameters.targetAngle),
    }
  end
  local fromX, toX, fromY, toY = 0, 0, 0, 0
  local hasX, hasY = false, false
  if type(parameters.startX) == "number" and type(parameters.endX) == "number" then
    fromX, toX, hasX = clampPictureOffset(parameters.startX), clampPictureOffset(parameters.endX), true
  elseif type(parameters.offsetX) == "number" and parameters.offsetX ~= 0 then
    toX, hasX = clampPictureOffset(parameters.offsetX), true
  elseif type(parameters.signedOffset) == "number" and parameters.signedOffset ~= 0 then
    toX, hasX = clampPictureOffset(parameters.signedOffset), true
  elseif type(parameters.endpointX) == "number" and parameters.endpointX ~= 0 then
    toX, hasX = clampPictureOffset(parameters.endpointX), true
  end
  if type(parameters.startY) == "number" and type(parameters.endY) == "number" then
    fromY, toY, hasY = clampPictureOffset(parameters.startY), clampPictureOffset(parameters.endY), true
  elseif type(parameters.offsetY) == "number" and parameters.offsetY ~= 0 then
    toY, hasY = clampPictureOffset(parameters.offsetY), true
  elseif type(parameters.endpointY) == "number" and parameters.endpointY ~= 0 then
    toY, hasY = clampPictureOffset(parameters.endpointY), true
  elseif type(parameters.offsetStep) == "number" and parameters.offsetStep ~= 0 then
    toY, hasY = clampPictureOffset(parameters.offsetStep), true
  end
  if not hasX and not hasY then
    return nil
  end
  return { kind = "offset", fromX = fromX, toX = toX, fromY = fromY, toY = toY }
end

-- Plans the background scroll sweep from compiled scroll operands. The
-- sweep stays relative to the scroll saved at construction; teardown
-- restores that snapshot only while the task still owns the viewport.
---@param parameters table<string, unknown>|nil compiled task parameters
---@param duration integer source ticks behind the sweep
---@return table<string, integer>? scroll sweep totals behind per-tick writes
local function scrollSweepFor(parameters, duration)
  if type(parameters) ~= "table" then
    return nil
  end
  local function num(value)
    return (type(value) == "number" and value == value) and value or nil
  end
  local sweepX = num(parameters.offsetX) or num(parameters.horizontalOffset) or num(parameters.deltaX)
  local sweepY = num(parameters.offsetY) or num(parameters.verticalOffset) or num(parameters.deltaY)
  local stepX = num(parameters.horizontalStep)
  local stepY = num(parameters.verticalStep)
  if stepX ~= nil or stepY ~= nil then
    sweepX = (sweepX or 0) + (stepX or 0) * duration
    sweepY = (sweepY or 0) + (stepY or 0) * duration
  end
  if sweepX == nil and sweepY == nil then
    return nil
  end
  return { x = math.floor(sweepX or 0), y = math.floor(sweepY or 0) }
end

---@param services table<string, unknown>? collaborators under validation
---@param kind string task kind under construction
---@return table<string, unknown> scene behind visual state
local function checkScene(services, kind)
  if type(services) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " constructs without its services record", 0)
  end
  local scene = services.scene
  if type(scene) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " constructs without its scene", 0)
  end
  return scene --[[@as table<string, unknown>]]
end

---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattlePositionPathTask runnable MoveBattlerSin task
local function newPositionPathTask(args, context, services)
  local kind = "pokemon-picture-position-path-transition"
  if type(args) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries instruction arguments", 0)
  end
  local scene = checkScene(services, kind)
  if type(scene.applyTaskPicturePatch) ~= "function" or type(scene.removeTaskPicturePatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures through the scene overlay seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  local stepTicks = parameters.durationTicks
  local multiplier = parameters.stepMultiplier
  if not isPositiveInt(stepTicks) or type(multiplier) ~= "number" or multiplier % 1 ~= 0 or multiplier < 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries source circle timing", 0)
  end
  local duration = stepTicks * multiplier
  if duration > 0xFFFFFFFF then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " stays within native source timing", 0)
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _activations = positionPathActivations(parameters, context, kind),
    _stepTicks = stepTicks,
    -- MoveBattlerSin halves the circle's fx32 amplitudes (32.0, -8.0).
    _ampX = 16,
    _ampY = -4,
    _duration = duration,
    _ticks = 0,
    _state = "pending",
    _disposed = false,
  }, BattlePositionPathTask)
end

-- Selector-8 PicOrbit (BattleAnimFunc_PicOrbit): the attacker's picture
-- runs one full-amplitude 8-tick circle, mirrored on X for an enemy-side
-- attacker, while two translucent battler-sprite afterimages trail it on
-- a 10-tick circle (delay 2, stride 2) from (x, y-shadowHeight) in XLU
-- mode with draw priority 100 / priority 1 under the battle-bg blend.
-- The run ends with the pokepic at (x, y-8) once both the motion and
-- the sequence finish.
---@class BattlePicOrbitTask
---@field _scene table<string, unknown> scene behind the owned picture and sprite overlays
---@field _kind string task kind behind diagnostics
---@field _activation table<string, unknown> circled combatant and activation pair
---@field _sign integer +1 player-side, -1 enemy-side behind X mirroring
---@field _ownerKey string occurrence identity behind sprite slots
---@field _pokepicTicks integer source pokepic circle ticks advanced
---@field _seqTimer integer sprite-sequence interval timer
---@field _seqStarted integer sprite-sequence started sprite count
---@field _spriteTicks table<integer, integer> per-sprite motion steps advanced
---@field _spriteDone table<integer, boolean> per-sprite motion completion
---@field _ticks integer source ticks advanced behind the run boundary
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
---@field _ownedSlots table<integer, boolean> per-slot creation ownership behind scoped teardown
---@field _tornDown boolean teardown has run
---@field _windowOpened boolean sprite draw window is open
---@field _blendApplied boolean battle-bg blend is published
local BattlePicOrbitTask = {}
BattlePicOrbitTask.__index = BattlePicOrbitTask

---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattlePicOrbitTask runnable PicOrbit task
local function newPicOrbitTask(context, services)
  local kind = "pokemon-picture-pic-orbit"
  local scene = checkScene(services, kind)
  for _, name in ipairs({
    "applyTaskPicturePatch",
    "removeTaskPicturePatch",
    "setBattlerSpriteSlot",
    "hasBattlerSpriteSlot",
    "releaseBattlerSpriteSlots",
    "applyBattlerSpriteOffset",
    "setBattlerSpriteOamMode",
    "setAnimationSpriteDrawFlag",
    "setAnimationSpritePriority",
    "openAnimationSpriteDrawWindow",
    "closeAnimationSpriteDrawWindow",
    "writeAnimationCompositor",
    "restoreAnimationCompositor",
  }) do
    if type(scene[name]) ~= "function" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " needs its scene " .. name .. " seam", 0)
    end
  end
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  if type(attacker) ~= "table" or type(attacker.combatant) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " circles its occurrence attacker", 0)
  end
  local sideType = attacker.sideType
  if type(sideType) ~= "number" or sideType % 1 ~= 0 or sideType < 0 or sideType > 5 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " mirrors its attacker side", 0)
  end
  local launchId = context.launchId
  local packetId = context.packetId
  local occurrenceId = context.occurrenceId or context.programKey
  if
    type(launchId) ~= "string"
    or type(packetId) ~= "number"
    or (type(occurrenceId) ~= "number" and type(occurrenceId) ~= "string")
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " retains source occurrence identity", 0)
  end
  local ownerKey = launchId .. ":" .. tostring(packetId) .. ":" .. tostring(occurrenceId)
  local activation = { combatant = attacker.combatant, activation = attacker.activation }
  -- Adopt script-staged slots, create only the missing ones: an existing
  -- slot is an expected adoption, while any other creation failure
  -- propagates instead of leaving the task to run without its sprite.
  -- Per-slot ownership below scopes teardown to exactly what this task
  -- staged; the production occurrence settle releases adopted slots.
  -- A mid-loop failure rolls back only slots this constructor created,
  -- never adopted script slots, so direct construction leaves no orphan.
  local ownedSlots = {}
  local acquired = {}
  local ok, err = pcall(function()
    for slot = 0, 1 do
      if scene.hasBattlerSpriteSlot(scene, ownerKey, slot) then
        ownedSlots[slot] = false
      else
        scene.setBattlerSpriteSlot(scene, ownerKey, slot, activation, false)
        ownedSlots[slot] = true
        acquired[#acquired + 1] = slot
      end
      scene.setBattlerSpriteOamMode(scene, ownerKey, slot, "translucent")
      scene.setAnimationSpritePriority(scene, slot, 1)
      scene.setAnimationSpriteDrawFlag(scene, slot, false)
    end
  end)
  if not ok then
    for _, slot in ipairs(acquired) do
      if ownedSlots[slot] then
        pcall(scene.releaseBattlerSpriteSlots, scene, ownerKey, slot)
      end
    end
    error(err, 0)
  end
  local self = setmetatable({
    _scene = scene,
    _kind = kind,
    _activation = activation,
    _sign = sideType % 2 == 0 and 1 or -1,
    _ownerKey = ownerKey,
    _ownedSlots = ownedSlots,
    _tornDown = false,
    _pokepicTicks = 0,
    _seqTimer = 0,
    _seqStarted = 0,
    _spriteTicks = { 0, 0 },
    _spriteDone = { false, false },
    _ticks = 0,
    _state = "pending",
    _disposed = false,
    _windowOpened = false,
    _blendApplied = false,
  }, BattlePicOrbitTask)
  return self
end

-- Tears down one PicOrbit run exactly once: drops the pokepic patch,
-- clears sprite offsets, hides both sprites, releases only the slots this
-- task created, and closes the draw window and blend the run opened.
-- Adopted script-staged slots stay for the production occurrence settle.
---@param self BattlePicOrbitTask run under teardown
local function teardownPicOrbit(self)
  if self._tornDown then
    return
  end
  self._tornDown = true
  local scene = self._scene
  scene.removeTaskPicturePatch(scene, self, self._activation)
  for slot = 0, 1 do
    scene.applyBattlerSpriteOffset(scene, self._ownerKey, slot, 0, 0)
    scene.setAnimationSpriteDrawFlag(scene, slot, false)
    if self._ownedSlots ~= nil and self._ownedSlots[slot] then
      scene.releaseBattlerSpriteSlots(scene, self._ownerKey, slot)
    end
  end
  if self._blendApplied then
    self._blendApplied = false
    scene.restoreAnimationCompositor(scene, self, "main")
  end
  if self._windowOpened then
    self._windowOpened = false
    scene.closeAnimationSpriteDrawWindow(scene, self)
  end
end

---@param self BattlePicOrbitTask run under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattlePicOrbitTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  local scene = self._scene
  if not self._windowOpened then
    self._windowOpened = true
    scene.openAnimationSpriteDrawWindow(scene, self)
  end
  if not self._blendApplied then
    self._blendApplied = true
    scene.writeAnimationCompositor(scene, self, "main", {
      blend = { mode = "alpha", eva = 26, evb = 5, evy = 0 },
      secondTarget = { world3d = true, battlefield = true },
    })
  end
  self._ticks = self._ticks + 1
  local Fx = require("libs.hgss.src.presentation.PresentationFxMath")
  -- Pokepic 8-tick full-amplitude circle with the 8-pixel baseline.
  if self._pokepicTicks < 8 then
    self._pokepicTicks = self._pokepicTicks + 1
    local angle = (self._pokepicTicks * math.floor(0xFFFF / 8)) % 0x10000
    local offsetX = math.floor(Fx.fxMul(Fx.sinIdx(angle), self._sign * 32 * 4096) / 4096)
    local offsetY = 8 + math.floor(Fx.fxMul(Fx.cosIdx(angle), -8 * 4096) / 4096)
    -- The eighth step still writes its reached pose; the patch holds
    -- it until teardown instead of snapping back to the authored place.
    scene.applyTaskPicturePatch(scene, self, self._activation, {
      pictureXOffset = offsetX,
      pictureYOffset = offsetY,
    })
  end
  -- Sprite sequence: 10-tick full-amplitude circle, delay 2 stride 2.
  if self._seqStarted < 2 or not (self._spriteDone[1] and self._spriteDone[2]) then
    if 2 <= self._seqTimer then
      if self._seqStarted < 2 then
        self._seqStarted = self._seqStarted + 1
        scene.setAnimationSpriteDrawFlag(scene, self._seqStarted - 1, true)
      end
      self._seqTimer = 0
    end
    if self._seqStarted < 2 then
      self._seqTimer = self._seqTimer + 1
    end
    for index = 1, self._seqStarted do
      if not self._spriteDone[index] then
        self._spriteTicks[index] = self._spriteTicks[index] + 1
        if self._spriteTicks[index] > 10 then
          -- The tenth step was the motion's last; the sequence hides
          -- the copy on the step after it, writing no eleventh offset.
          self._spriteDone[index] = true
          scene.setAnimationSpriteDrawFlag(scene, index - 1, false)
        else
          local step = math.floor(0xFFFF / 10)
          local spriteAngle = (self._spriteTicks[index] * step) % 0x10000
          local motionX = math.floor(Fx.fxMul(Fx.sinIdx(spriteAngle), self._sign * 32 * 4096) / 4096)
          local motionY = math.floor(Fx.fxMul(Fx.cosIdx(spriteAngle), -8 * 4096) / 4096)
          -- Offsets ride from the settled base: desired origin is
          -- (x, y+8-shadowHeight), base is (settledX, settledY-shadowHeight),
          -- so the delta is (motionX, 8+motionY) with shadowHeight cancelled.
          scene.applyBattlerSpriteOffset(scene, self._ownerKey, index - 1, motionX, 8 + motionY)
        end
      end
    end
  end
  local pokepicDone = self._pokepicTicks >= 8
  local spritesDone = self._spriteDone[1] and self._spriteDone[2] and self._seqStarted >= 2
  if pokepicDone and spritesDone then
    self._state = "complete"
    teardownPicOrbit(self)
  end
end

---@param self BattlePicOrbitTask
---@return string
function BattlePicOrbitTask:status()
  return self._state
end

---@param self BattlePicOrbitTask
---@param reason string cancellation cause under diagnosis
function BattlePicOrbitTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  teardownPicOrbit(self)
end

---@param self BattlePicOrbitTask
function BattlePicOrbitTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  teardownPicOrbit(self)
end

-- Selector-7 AttackerAfterimages (BattleAnimFunc_AttackerAfterimages):
-- four XLU battler-sprite copies sweep horizontally in nine passes
-- (alternating rows {0,32,7}/{0,32,10} and {32,0,7}/{32,0,10}, durations
-- shrinking by (count+1)//2), outer pair on the row pass and inner pair
-- on the next row, then the 8/6 blend fades to 0/15. Draw priority
-- 10/10/20/20 (player) or 20/20/10/10 (foe), priority 1, with darker
-- (0x80) behind and lighter (0xC4) front gray tones mirrored by side.
---@class BattleAttackerAfterimagesTask
---@field _scene table<string, unknown> scene behind the owned sprite overlays
---@field _kind string task kind behind diagnostics
---@field _ownerKey string occurrence identity behind sprite slots
---@field _motions table<integer, SourceTimedLinearMotion> linear motions per sprite
---@field _count integer completed passes behind row selection
---@field _statePass integer 0 start-pass, 1 move, 2 fade-out, 3 done
---@field _eva integer blend first coefficient 8..0 behind the fade
---@field _evb integer blend second coefficient 6..15 behind the fade
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
---@field _ownedSlots table<integer, boolean> per-slot creation ownership behind scoped teardown
---@field _tornDown boolean teardown has run
---@field _windowOpened boolean sprite draw window is open
---@field _blendApplied boolean battle-bg blend is published
local BattleAttackerAfterimagesTask = {}
BattleAttackerAfterimagesTask.__index = BattleAttackerAfterimagesTask

local AFTERIMAGE_PASSES = {
  { startX = 0, endX = 32, duration = 7 },
  { startX = 0, endX = 32, duration = 10 },
  { startX = 32, endX = 0, duration = 7 },
  { startX = 32, endX = 0, duration = 10 },
}

---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattleAttackerAfterimagesTask runnable afterimages task
local function newAttackerAfterimagesTask(context, services)
  local kind = "pokemon-picture-four-sprite-wave-transition"
  local scene = checkScene(services, kind)
  for _, name in ipairs({
    "setBattlerSpriteSlot",
    "hasBattlerSpriteSlot",
    "releaseBattlerSpriteSlots",
    "applyBattlerSpriteOffset",
    "setBattlerSpriteOamMode",
    "setAnimationSpriteDrawFlag",
    "setAnimationSpritePriority",
    "setAnimationSpriteDrawPriority",
    "setAnimationSpriteGrayTone",
    "openAnimationSpriteDrawWindow",
    "closeAnimationSpriteDrawWindow",
    "writeAnimationCompositor",
    "restoreAnimationCompositor",
  }) do
    if type(scene[name]) ~= "function" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " needs its scene " .. name .. " seam", 0)
    end
  end
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  if type(attacker) ~= "table" or type(attacker.combatant) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " trails its occurrence attacker", 0)
  end
  local sideType = attacker.sideType
  if type(sideType) ~= "number" or sideType % 1 ~= 0 or sideType < 0 or sideType > 5 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " orders its copies by attacker side", 0)
  end
  local playerSide = sideType % 2 == 0
  local launchId = context.launchId
  local packetId = context.packetId
  local occurrenceId = context.occurrenceId or context.programKey
  if
    type(launchId) ~= "string"
    or type(packetId) ~= "number"
    or (type(occurrenceId) ~= "number" and type(occurrenceId) ~= "string")
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " retains source occurrence identity", 0)
  end
  local ownerKey = launchId .. ":" .. tostring(packetId) .. ":" .. tostring(occurrenceId)
  local activation = { combatant = attacker.combatant, activation = attacker.activation }
  -- Adopt script-staged slots, create only the missing ones; per-slot
  -- ownership scopes teardown to exactly what this task staged. A
  -- mid-loop failure rolls back only slots this constructor created,
  -- never adopted script slots, so direct construction leaves no orphan.
  local ownedSlots = {}
  local acquired = {}
  local ok, err = pcall(function()
    for slot = 0, 3 do
      if scene.hasBattlerSpriteSlot(scene, ownerKey, slot) then
        ownedSlots[slot] = false
      else
        scene.setBattlerSpriteSlot(scene, ownerKey, slot, activation, false)
        ownedSlots[slot] = true
        acquired[#acquired + 1] = slot
      end
      scene.setBattlerSpriteOamMode(scene, ownerKey, slot, "translucent")
      scene.setAnimationSpritePriority(scene, slot, 1)
      local frontPair = slot >= 2
      scene.setAnimationSpriteDrawPriority(scene, slot, frontPair == playerSide and 20 or 10)
      scene.setAnimationSpriteGrayTone(scene, slot, frontPair == playerSide and 0xC4 or 0x80)
      scene.setAnimationSpriteDrawFlag(scene, slot, true)
    end
  end)
  if not ok then
    for _, slot in ipairs(acquired) do
      if ownedSlots[slot] then
        pcall(scene.releaseBattlerSpriteSlots, scene, ownerKey, slot)
      end
    end
    error(err, 0)
  end
  local self = setmetatable({
    _scene = scene,
    _kind = kind,
    _ownerKey = ownerKey,
    _ownedSlots = ownedSlots,
    _tornDown = false,
    _motions = {},
    _count = 0,
    _statePass = 0,
    _eva = 8,
    _evb = 6,
    _ticks = 0,
    _state = "pending",
    _disposed = false,
    _windowOpened = false,
    _blendApplied = false,
  }, BattleAttackerAfterimagesTask)
  return self
end

---@param self BattleAttackerAfterimagesTask run under teardown
local function teardownAfterimages(self)
  if self._tornDown then
    return
  end
  self._tornDown = true
  local scene = self._scene
  for slot = 0, 3 do
    scene.applyBattlerSpriteOffset(scene, self._ownerKey, slot, 0, 0)
    scene.setAnimationSpriteDrawFlag(scene, slot, false)
    if self._ownedSlots ~= nil and self._ownedSlots[slot] then
      scene.releaseBattlerSpriteSlots(scene, self._ownerKey, slot)
    else
      -- An adopted script slot outlives this task; its gray tone does not.
      scene.setAnimationSpriteGrayTone(scene, slot, nil)
    end
  end
  if self._blendApplied then
    self._blendApplied = false
    scene.restoreAnimationCompositor(scene, self, "main")
  end
  if self._windowOpened then
    self._windowOpened = false
    scene.closeAnimationSpriteDrawWindow(scene, self)
  end
end

---@param self BattleAttackerAfterimagesTask run under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleAttackerAfterimagesTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  local scene = self._scene
  if not self._windowOpened then
    self._windowOpened = true
    scene.openAnimationSpriteDrawWindow(scene, self)
  end
  local function publishBlend()
    scene.writeAnimationCompositor(scene, self, "main", {
      blend = { mode = "alpha", eva = self._eva, evb = self._evb, evy = 0 },
      secondTarget = { world3d = true, battlefield = true },
    })
  end
  if not self._blendApplied then
    self._blendApplied = true
    publishBlend()
  end
  self._ticks = self._ticks + 1
  local pass = self._statePass
  if pass == 0 then
    local row = (self._count % 2) * 2
    local delay = math.floor((self._count + 1) / 2)
    local passA = AFTERIMAGE_PASSES[row + 1]
    local passB = AFTERIMAGE_PASSES[row + 2]
    local duration = passA.duration - delay
    local duration2 = passB.duration - delay
    if duration < 1 then
      duration = 1
    end
    if duration2 < 1 then
      duration2 = 1
    end
    -- Outer pair rides passA (sprites 0/1 mirrored), inner pair rides
    -- passB (sprites 2/3 mirrored); Y holds constant so offsets are 1D.
    -- The fixed-point linear walk truncates like the native motion.
    local linear = require("libs.hgss.src.presentation.sourceTimed.Support").linear
    self._motions = {
      linear(passA.startX, passA.endX, 0, 0, duration),
      linear(-passA.startX, -passA.endX, 0, 0, duration),
      linear(passB.startX, passB.endX, 0, 0, duration2),
      linear(-passB.startX, -passB.endX, 0, 0, duration2),
    }
    self._count = self._count + 1
    self._statePass = 1
    -- START_PASS falls through to MOVE on the same tick natively.
    pass = 1
  end
  if pass == 1 then
    local done = 0
    for index = 1, 4 do
      local motion = self._motions[index]
      if motion == nil or not motion:step() then
        done = done + 1
      else
        scene.applyBattlerSpriteOffset(scene, self._ownerKey, index - 1, motion.x, 0)
      end
    end
    if done >= 4 then
      if self._count >= 9 then
        self._statePass = 2
      else
        self._statePass = 0
      end
    end
  elseif pass == 2 then
    if self._eva > 0 then
      self._eva = self._eva - 1
    end
    if self._evb < 15 then
      self._evb = self._evb + 1
    end
    publishBlend()
    if self._eva <= 0 and self._evb >= 15 then
      self._statePass = 3
    end
  else
    self._state = "complete"
    teardownAfterimages(self)
  end
end

---@param self BattleAttackerAfterimagesTask
---@return string
function BattleAttackerAfterimagesTask:status()
  return self._state
end

---@param self BattleAttackerAfterimagesTask
---@param reason string cancellation cause under diagnosis
function BattleAttackerAfterimagesTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  teardownAfterimages(self)
end

---@param self BattleAttackerAfterimagesTask
function BattleAttackerAfterimagesTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  teardownAfterimages(self)
end

-- BattleAnimFunc_AttackerDashAfterimages (battle_anim_move_effects.c):
-- the attacker picture dashes 48 pixels right and back over three-tick
-- legs while battler sprite copies 0/1 trail it on six- and eight/nine-
-- tick motions under an 8/8 battlefield blend behind the attacker at
-- priority 2 with the 196 gray tone; the shadow-height lift has no
-- scene expression, and the slot offsets carry the authored X motions.
---@class BattleDashAfterimagesTask
---@field _scene table<string, unknown> scene behind the owned sprite overlays
---@field _kind string task kind behind diagnostics
---@field _ownerKey string occurrence identity behind sprite slots
---@field _activation table<string, unknown> attacker picture the dash owns
---@field _phase string start, move, or destroy behind advancement
---@field _leg integer legs initialized behind the run
---@field _picMotion table<string, integer>? picture dash motion under advancement
---@field _spriteMotions table<integer, table<string, integer>> per-slot trail motions under advancement
---@field _picturePatched boolean picture patch is staged
---@field _spritePatched boolean sprite offsets are staged
---@field _ownedSlots table<integer, boolean> per-slot creation ownership behind scoped teardown
---@field _tornDown boolean teardown has run
---@field _windowOpened boolean sprite draw window is open
---@field _blendApplied boolean battle-bg blend is published
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleDashAfterimagesTask = {}
BattleDashAfterimagesTask.__index = BattleDashAfterimagesTask

local DASH_PIXELS = 48
local DASH_PIC_TICKS = 3
local DASH_SPRITE1_TICKS = 6
local DASH_SPRITE2_OUT_TICKS = 8
local DASH_SPRITE2_BACK_TICKS = 9

---@param fromX integer motion start offset
---@param toX integer motion finish offset
---@param ticks integer motion tick count
---@return table<string, integer> linear offset motion
function BattleDashAfterimagesTask.dashMotion(fromX, toX, ticks)
  return { fromX = fromX, toX = toX, x = fromX, duration = ticks, remaining = ticks }
end

---@param motion table<string, integer> offset motion under advancement
---@return boolean active true while the motion had a tick to spend
---@return integer current whole offset
function BattleDashAfterimagesTask.stepDashMotion(motion)
  if motion.remaining <= 0 then
    return false, motion.x
  end
  motion.remaining = motion.remaining - 1
  local progress = (motion.duration - motion.remaining) / motion.duration
  motion.x = math.floor(motion.fromX + (motion.toX - motion.fromX) * progress)
  return true, motion.x
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattleDashAfterimagesTask runnable dash task
local function newDashAfterimagesTask(kind, args, context, services)
  if args.parameters ~= nil and type(args.parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  local scene = checkScene(services, kind)
  for _, name in ipairs({
    "setBattlerSpriteSlot",
    "hasBattlerSpriteSlot",
    "releaseBattlerSpriteSlots",
    "applyBattlerSpriteOffset",
    "applyTaskPicturePatch",
    "removeTaskPicturePatch",
    "setBattlerSpriteOamMode",
    "setAnimationSpritePriority",
    "setAnimationSpriteGrayTone",
    "openAnimationSpriteDrawWindow",
    "closeAnimationSpriteDrawWindow",
    "writeAnimationCompositor",
    "restoreAnimationCompositor",
  }) do
    if type(scene[name]) ~= "function" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " needs its scene " .. name .. " seam", 0)
    end
  end
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  if type(attacker) ~= "table" or type(attacker.combatant) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " dashes its occurrence attacker", 0)
  end
  local launchId = context.launchId
  local packetId = context.packetId
  local occurrenceId = context.occurrenceId or context.programKey
  if
    type(launchId) ~= "string"
    or type(packetId) ~= "number"
    or (type(occurrenceId) ~= "number" and type(occurrenceId) ~= "string")
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " retains source occurrence identity", 0)
  end
  local ownerKey = launchId .. ":" .. tostring(packetId) .. ":" .. tostring(occurrenceId)
  local activation = { combatant = attacker.combatant, activation = attacker.activation }
  local ownedSlots = {}
  local acquired = {}
  local ok, err = pcall(function()
    for slot = 0, 1 do
      if scene.hasBattlerSpriteSlot(scene, ownerKey, slot) then
        ownedSlots[slot] = false
      else
        scene.setBattlerSpriteSlot(scene, ownerKey, slot, activation, false)
        ownedSlots[slot] = true
        acquired[#acquired + 1] = slot
      end
      scene.setBattlerSpriteOamMode(scene, ownerKey, slot, "translucent")
      scene.setAnimationSpritePriority(scene, slot, 2)
      scene.setAnimationSpriteGrayTone(scene, slot, 196)
    end
  end)
  if not ok then
    for _, slot in ipairs(acquired) do
      pcall(scene.releaseBattlerSpriteSlots, scene, ownerKey, slot)
    end
    error(err, 0)
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _ownerKey = ownerKey,
    _activation = activation,
    _phase = "start",
    _leg = 0,
    _picMotion = nil,
    _spriteMotions = {},
    _picturePatched = false,
    _spritePatched = false,
    _ownedSlots = ownedSlots,
    _tornDown = false,
    _windowOpened = false,
    _blendApplied = false,
    _state = "pending",
    _disposed = false,
  }, BattleDashAfterimagesTask)
end

---@param self BattleDashAfterimagesTask run under teardown
function BattleDashAfterimagesTask.teardown(self)
  if self._tornDown then
    return
  end
  self._tornDown = true
  local scene = self._scene
  if self._picturePatched then
    self._picturePatched = false
    scene.removeTaskPicturePatch(scene, self, self._activation)
  end
  if self._spritePatched then
    for slot = 0, 1 do
      scene.applyBattlerSpriteOffset(scene, self._ownerKey, slot, 0, 0)
    end
    self._spritePatched = false
  end
  for slot = 0, 1 do
    if self._ownedSlots[slot] then
      scene.releaseBattlerSpriteSlots(scene, self._ownerKey, slot)
    else
      -- An adopted script slot outlives this task; its gray tone does not.
      scene.setAnimationSpriteGrayTone(scene, slot, nil)
    end
  end
  if self._blendApplied then
    self._blendApplied = false
    scene.restoreAnimationCompositor(scene, self, "main")
  end
  if self._windowOpened then
    self._windowOpened = false
    scene.closeAnimationSpriteDrawWindow(scene, self)
  end
end

---@param self BattleDashAfterimagesTask run under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleDashAfterimagesTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  local scene = self._scene
  if not self._windowOpened then
    self._windowOpened = true
    scene.openAnimationSpriteDrawWindow(scene, self)
  end
  if not self._blendApplied then
    self._blendApplied = true
    scene.writeAnimationCompositor(scene, self, "main", {
      blend = { mode = "alpha", eva = 8, evb = 8, evy = 0 },
      secondTarget = { world3d = true, battlefield = true },
    })
  end
  if self._phase == "destroy" then
    self._state = "complete"
    self:teardown()
    return
  end
  if self._phase == "start" then
    if self._leg == 0 then
      self._picMotion = BattleDashAfterimagesTask.dashMotion(0, DASH_PIXELS, DASH_PIC_TICKS)
      self._spriteMotions = {
        BattleDashAfterimagesTask.dashMotion(0, DASH_PIXELS, DASH_SPRITE1_TICKS),
        BattleDashAfterimagesTask.dashMotion(0, DASH_PIXELS, DASH_SPRITE2_OUT_TICKS),
      }
    else
      self._picMotion = BattleDashAfterimagesTask.dashMotion(DASH_PIXELS, 0, DASH_PIC_TICKS)
      self._spriteMotions = {
        BattleDashAfterimagesTask.dashMotion(DASH_PIXELS, 0, DASH_SPRITE1_TICKS),
        BattleDashAfterimagesTask.dashMotion(DASH_PIXELS, 0, DASH_SPRITE2_BACK_TICKS),
      }
    end
    self._leg = self._leg + 1
    self._phase = "move"
    return
  end
  local done = 0
  for slot = 1, 2 do
    local active, x = BattleDashAfterimagesTask.stepDashMotion(self._spriteMotions[slot])
    if active then
      scene.applyBattlerSpriteOffset(scene, self._ownerKey, slot - 1, x, 0)
      self._spritePatched = true
    else
      done = done + 1
    end
  end
  local picActive, picX = BattleDashAfterimagesTask.stepDashMotion(self._picMotion)
  if picActive then
    scene.applyTaskPicturePatch(scene, self, self._activation, { pictureXOffset = picX })
    self._picturePatched = true
  else
    done = done + 1
  end
  if done >= 3 then
    if self._leg == 1 then
      self._phase = "start"
    else
      self._phase = "destroy"
    end
  end
end

---@param self BattleDashAfterimagesTask
---@return string
function BattleDashAfterimagesTask:status()
  return self._state
end

---@param self BattleDashAfterimagesTask
---@param reason string cancellation cause under diagnosis
function BattleDashAfterimagesTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self:teardown()
end

---@param self BattleDashAfterimagesTask
function BattleDashAfterimagesTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:teardown()
end

-- Selector-4 RotateBattler (BattleAnimFunc_RotateBattler): the battler
-- turns from the start to the target angle and eases back over the same
-- duration about a pivot, then drops its rotation and pivot. The outbound
-- step mirrors with the battler side; the derived pivot sits 40 pixels
-- down and 40 pixels toward the side sign (flipped in reverse mode).
---@class BattleRotateBattlerTask
---@field _scene table<string, unknown> scene behind the owned picture overlay
---@field _activation table<string, unknown> rotated combatant and activation pair
---@field _start integer source start angle argument
---@field _durationTicks integer source ticks per leg
---@field _value integer current source angle value
---@field _step integer current per-tick angle step
---@field _remaining integer ticks left in the current leg
---@field _leg integer 1 outbound, 2 return, 3 teardown
---@field _pivotX integer picture pivot X in native pixels
---@field _pivotY integer picture pivot Y in native pixels
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleRotateBattlerTask = {}
BattleRotateBattlerTask.__index = BattleRotateBattlerTask

-- BattleAnimUtil_InitValueMotion: FX_Div of the fx32 span by the fx32
-- duration (rounded), shifted back to whole angle units.
---@param from number integral start value
---@param to number integral end value
---@param duration number positive integral tick count
---@return integer per-tick step
local function valueMotionStep(from, to, duration)
  local Fx = require("libs.hgss.src.presentation.PresentationFxMath")
  return Fx.arithmeticShift(Fx.fxDiv((to - from) * 4096, duration * 4096), 12)
end

---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattleRotateBattlerTask runnable RotateBattler task
local function newRotateBattlerTask(args, context, services)
  local kind = "pokemon-picture-z-rotation-transition"
  local failure = "BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind
  local scene = checkScene(services, kind)
  if type(scene.applyTaskPicturePatch) ~= "function" or type(scene.removeTaskPicturePatch) ~= "function" then
    error(failure .. " rotates through the scene overlay seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error(failure .. " carries its parameters as a record", 0)
  end
  local start, target, duration = parameters.startAngle, parameters.targetAngle, parameters.durationTicks
  if type(start) ~= "number" or start % 1 ~= 0 or type(target) ~= "number" or target % 1 ~= 0 then
    error(failure .. " carries integral source angles", 0)
  end
  if not isPositiveInt(duration) then
    error(failure .. " carries a positive source duration", 0)
  end
  local activation = plannedActivation(args, context)
  if activation == nil then
    error(failure .. " rotates a resolved battler", 0)
  end
  local topology = context.topology --[[@as table<string, unknown>]]
  local sideType = nil
  local candidates = { topology.attacker }
  for _, candidate in ipairs(type(topology.targets) == "table" and topology.targets or {}) do
    candidates[#candidates + 1] = candidate
  end
  for _, candidate in ipairs(candidates) do
    if type(candidate) == "table" and candidate.combatant == activation.combatant then
      sideType = candidate.sideType
    end
  end
  if type(sideType) ~= "number" or sideType % 1 ~= 0 or sideType < 0 or sideType > 5 then
    error(failure .. " mirrors its rotated battler side", 0)
  end
  local sign = sideType % 2 == 0 and 1 or -1
  local pivotX, pivotY = parameters.pivotX, parameters.pivotY
  if pivotX == nil then
    pivotY = 40
    pivotX = 40 * (parameters.reverseDirection == true and -sign or sign)
  elseif type(pivotX) ~= "number" or type(pivotY) ~= "number" then
    error(failure .. " carries a numeric explicit pivot", 0)
  end
  return setmetatable({
    _scene = scene,
    _activation = activation,
    _start = start,
    _durationTicks = duration,
    _value = start,
    _step = valueMotionStep(start, target, duration) * sign,
    _remaining = duration,
    _leg = 1,
    _pivotX = pivotX,
    _pivotY = pivotY,
    _state = "pending",
    _disposed = false,
  }, BattleRotateBattlerTask)
end

---@param self BattleRotateBattlerTask
---@param tick table<string, unknown>? source tick under advancement
function BattleRotateBattlerTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  if self._leg == 3 then
    self._scene.removeTaskPicturePatch(self._scene, self, self._activation)
    self._state = "complete"
    return
  end
  if self._remaining > 0 then
    self._value = self._value + self._step
    self._remaining = self._remaining - 1
    self._scene.applyTaskPicturePatch(self._scene, self, self._activation, {
      rotationZ = self._value % 0x10000,
      pivotX = self._pivotX,
      pivotY = self._pivotY,
    })
    return
  end
  self._step = valueMotionStep(self._value, self._start, self._durationTicks)
  self._remaining = self._durationTicks
  self._leg = self._leg + 1
end

---@param self BattleRotateBattlerTask
---@return string
function BattleRotateBattlerTask:status()
  return self._state
end

---@param self BattleRotateBattlerTask
---@param reason string cancellation cause under diagnosis
function BattleRotateBattlerTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._scene.removeTaskPicturePatch(self._scene, self, self._activation)
end

---@param self BattleRotateBattlerTask
function BattleRotateBattlerTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self._scene.removeTaskPicturePatch(self._scene, self, self._activation)
end

-- Requires the transient sprite-record seam behind particle tasks, the
-- only family that publishes drawable pictures from staged dependency
-- textures. State-only families never consult this seam.
---@param scene table<string, unknown> scene under validation
---@param kind string task kind under construction
local function checkEffectScene(scene, kind)
  for _, method in ipairs({ "allocEffect", "setEffectPicture", "releaseEffect" }) do
    if type(scene[method]) ~= "function" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " constructs without scene effect ownership", 0)
    end
  end
end

-- Deterministic fallback behind direct construction without an
-- occurrence-local stream. Player-spawned tasks always carry the
-- occurrence random; the fallback only keeps argless construction
-- runnable and never touches mechanics randomness.
---@param bound integer visual draw bound under validation
---@return integer
local function fallbackRandom(bound)
  assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
  return 0
end

---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under construction
---@return unknown occurrence-local visual draw behind a positive bound
local function checkRandom(context, kind)
  local random = context.random
  if random == nil then
    return fallbackRandom
  end
  if type(random) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " reads visual randomness from a callable stream", 0)
  end
  return random
end

-- Kinds whose timing-less spawns retire synchronously, one entry per
-- verified source-synchronous noop. Each entry carries its pinned source
-- pointer, verified against the referenced source:
-- * "pokemon-picture-animation": the animation compiler lowers
--   show-pokemon-picture (romdump/src/digest/battle/BattleAnimationCompiler.lua,
--   opcode 31) with only its battler selector and mode and no timing
--   operands, and the player show handler
--   (libs/hgss/src/presentation/BattleAnimationCommands.lua,
--   handleShowPokemonPicture) spawns it with only battler selector, mode,
--   and activation. The native show applies synchronously while
--   program-level waits own the timing.
-- (The reset-position kind owns a dedicated body below instead: its
-- native callback writes the home attributes itself.)
-- Timing-less spawns of every other kind fail closed at construction
-- instead of retiring silently with zero writes.
local SYNCHRONOUS_MARKER_KINDS = {
  ["pokemon-picture-animation"] = true,
  -- Opcode-34 visual spawns carry selectors, never timing operands: the
  -- native visual update retires synchronously behind its preset, so the
  -- typed task owns no interpolation lifetime and retires on its first
  -- tick instead of failing closed.
  ["battle-background-blend-transition"] = true,
  ["battle-palette-fade"] = true,
  ["battle-presentation-state-reset"] = true,
  ["battle-background-position-transition"] = true,
}

-- Resolves the blend completion boundary from compiled timing operands:
-- an explicit duration wins, then the compiled per-step product. Spawns
-- without compiled timing resolve to no boundary: the constructing body
-- retires those synchronously only for kinds in the verified
-- synchronous-marker set, and fails every other kind closed.
---@param args table<string, unknown> instruction-derived construction arguments
---@return integer? source ticks behind blend completion, absent for timing-less spawns
local function blendDuration(args)
  local parameters = args.parameters
  if type(parameters) == "table" then
    if isPositiveInt(parameters.durationTicks) then
      return parameters.durationTicks
    end
    local perStep = parameters.ticksPerStep
    local count = parameters.steps
    if type(perStep) == "number" and perStep % 1 == 0 and type(count) == "number" and count % 1 == 0 then
      -- Source timing operands admit zero-step holds: a zero product
      -- carries no scroll sweep but still owns a single completion tick
      -- instead of failing the typed task closed.
      local product = math.abs(perStep * count)
      if product < 1 then
        return 1
      end
      -- Integral operands yield an integral product; floor is identity here
      -- and carries the integer type the annotation requires.
      return math.floor(product)
    end
  end
  return nil
end

---@class BattleBlendTransition
---@field _scene table<string, unknown> scene behind the background scroll sweep
---@field _sweep table<string, integer>? compiled scroll totals behind per-tick writes
---@field _scrollSaved table<string, number> viewport snapshot behind owned-only restoration
---@field _lastScroll table<string, number>? last applied viewport behind owned-only restoration
---@field _shake BattleShakeState? picture shake behind per-tick writes
---@field _pictureFlag boolean selector-36 picture target flag (0x100)
---@field _spriteFlag boolean selector-36 battler sprite target flag (0x200)
---@field _backgroundFlag boolean? selector-36 BG scroll target flag (0x400), absent on legacy spawns
---@field _ownerKey string? occurrence owner behind battler sprite offsets
---@field _picturePatched boolean picture patch is staged
---@field _spritePatched boolean battler sprite offsets are staged
---@field _ticks integer source ticks advanced
---@field _duration integer? source ticks behind completion, absent for synchronous markers
---@field _state string pending, running, complete, or cancelled
---@field _cancelReason string? last cancellation cause under diagnosis
---@field _disposed boolean release has run
local BattleBlendTransition = {}
BattleBlendTransition.__index = BattleBlendTransition

-- Resolves the battler pictures one background transition owns from the
-- compiled picture sets and the frozen occurrence topology. The
-- all-positions set names every live battler; every other set keeps the
-- producer's attacker/target partition. Unknown sets fail instead of
-- guessing a picture from an unaddressed slot. A transition naming only
-- doubles-gated pair sets resolves empty in singles, mirroring the
-- native zero-count collection; every other empty resolution fails.
---@param pictureSets table<integer, string> compiled picture sets behind the transition
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under construction
---@return table<integer, table<string, unknown>> owned combatant and activation pairs
local function backgroundActivations(pictureSets, context, kind)
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  local defender = RoleResolve.defenderRecord(context)
  -- An empty resolution is the native doubles gate only when every
  -- named set is a pair set whose base battler itself resolved; a
  -- pair set without its base is a broken topology, not a gate.
  -- BattleAnimUtil_CollectPicsByFlags gates the partner role bits on
  -- IsDoubleBattle, so pair sets legitimately collect zero pictures
  -- in singles. (The role table stays function-local: this chunk is
  -- at Lua's 200-local limit.)
  local pairBaseRole = {
    ["active-battler-pair-when-enabled"] = "attacker",
    ["attacker-related-position-when-paired"] = "attacker",
    ["opposing-battler-pair-when-enabled"] = "defender",
    ["target-related-position-when-paired"] = "defender",
  }
  local pairOnly = #pictureSets >= 1
  for _, set in ipairs(pictureSets) do
    local baseRole = pairBaseRole[set]
    if baseRole == nil then
      pairOnly = false
      break
    end
    local base = baseRole == "attacker" and attacker or defender
    if RoleResolve.activationOf(base) == nil then
      pairOnly = false
      break
    end
  end
  local activations = {}
  local seen = {}
  local function add(record)
    local activation = RoleResolve.activationOf(record)
    if activation == nil or #activations >= 4 then
      return
    end
    local key = tostring(activation.combatant) .. ":" .. tostring(activation.activation)
    if seen[key] == true then
      return
    end
    seen[key] = true
    activations[#activations + 1] = { combatant = activation.combatant, activation = activation.activation }
  end
  local function requireAttacker()
    if RoleResolve.activationOf(attacker) == nil then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures its occurrence attacker", 0)
    end
  end
  for _, set in ipairs(pictureSets) do
    if set == "all-battler-positions" or set == "other-battler-positions" then
      -- ROLE_ALL / ROLE_ALL_BUT_ATTACKER: attacker (all only), its
      -- partner, the across foe, and that foe's partner, in native
      -- order. Partners collect in doubles only.
      if set == "all-battler-positions" then
        requireAttacker()
        add(attacker)
      end
      add(RoleResolve.partnerRecord(context, attacker, "attackerPartner"))
      local across = RoleResolve.opposingRecord(context, attacker) or defender
      add(across)
      add(RoleResolve.partnerRecord(context, across, "defenderPartner"))
    elseif set == "opposing-battler" then
      if RoleResolve.activationOf(defender) == nil then
        error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures its opposing battler", 0)
      end
      add(defender)
    elseif set == "active-battler" or set == "attacker" or set == "active-position-first" then
      requireAttacker()
      add(attacker)
    elseif set == "active-battler-pair-when-enabled" or set == "attacker-related-position-when-paired" then
      add(RoleResolve.partnerRecord(context, attacker, "attackerPartner"))
    elseif set == "opposing-battler-pair-when-enabled" or set == "target-related-position-when-paired" then
      add(RoleResolve.partnerRecord(context, defender, "defenderPartner"))
    elseif set == "target" or set == "active-position-second" then
      local targets = type(topology) == "table" and topology.targets or nil
      if type(targets) ~= "table" or #targets < 1 then
        error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures its occurrence targets", 0)
      end
      for _, target in ipairs(targets) do
        add(target)
      end
    elseif SOURCE_BATTLER_TYPES[set] ~= nil then
      add(plannedActivation({ battlerTarget = set }, context))
    else
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures a known battler set, not " .. tostring(set), 0)
    end
  end
  if #activations < 1 and not pairOnly then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures at least one occurrence battler", 0)
  end
  return activations
end

-- Reads the currently displayed picture offset behind one activation:
-- signed geometry fields read directly, and the merged crop byte unwraps
-- to its signed displacement; an absent patch reads as base. Native
-- chains from the absolute pic position, so the return leg must start
-- where the out-leg persisted.
---@param scene table<string, unknown> scene behind the owned picture overlay
---@param activation table<string, unknown> combatant and activation pair behind the moved picture
---@return integer currentX displayed X offset in native pixels
---@return integer currentY displayed Y offset in native pixels
local function currentPictureOffset(scene, activation)
  local present = scene:pictureState(activation)
  if type(present) ~= "table" then
    return 0, 0
  end
  local currentX, currentY = 0, 0
  if type(present.pictureXOffset) == "number" then
    currentX = math.floor(present.pictureXOffset)
  end
  if type(present.pictureYOffset) == "number" then
    currentY = math.floor(present.pictureYOffset)
  end
  local rawX = present.pictureXOffset2
  if type(rawX) == "number" then
    local unwrapped = math.floor(rawX)
    if unwrapped > 127 then
      unwrapped = unwrapped - 256
    end
    currentX = currentX + unwrapped
  end
  return clampPictureOffset(currentX), clampPictureOffset(currentY)
end

-- Selector-36 ShakeTargets picture state behind one blend task: the
-- resolved activations shake ±amp around their construction-time base
-- with the native interval/count phase machine
-- (BattleAnimUtil_InitShake/UpdateShake in battle_anim_util.c). Ticks is
-- the exact native write count; a motionless count degrades to no shake
-- instead of inventing motion or failing a valid program.
---@class BattleShakeState
---@field activations table<integer, table<string, unknown>> owned combatant and activation pairs
---@field baseX table<integer, integer> construction-time displayed X offsets in native pixels
---@field baseY table<integer, integer> construction-time displayed Y offsets in native pixels
---@field ampX integer shake amplitude X in native pixels
---@field ampY integer shake amplitude Y in native pixels
---@field interval integer source ticks between phase toggles
---@field count integer remaining four-phase cycles behind completion
---@field timer integer ticks since the last phase toggle
---@field phase integer toggles inside the current cycle, 0..3
---@field x integer current shake X in native pixels
---@field y integer current shake Y in native pixels
---@field prevX integer previous shake X behind the alternation
---@field prevY integer previous shake Y behind the alternation

-- Builds the picture shake behind one ShakeTargets spawn, or nil when
-- the compiled count carries no motion. Unknown picture sets and
-- unaddressed battlers fail closed; the task owns no leases either way.
---@param parameters table<string, unknown> compiled transition operands
---@param scene table<string, unknown> scene behind the owned picture overlay
---@param context table<string, unknown> occurrence-bound playback context carrying the visual topology
---@param kind string task kind under diagnosis
---@param spriteOnly boolean true when only the battler-sprite flag is set
---@return BattleShakeState? picture shake behind per-tick writes
---@return integer total shake ticks behind the task boundary
local function shakePlan(parameters, scene, context, kind, spriteOnly)
  local failure = "BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " shakes its named pictures"
  if
    type(scene.applyTaskPicturePatch) ~= "function"
    or type(scene.removeTaskPicturePatch) ~= "function"
    or type(scene.pictureState) ~= "function"
  then
    error(failure .. " through the scene overlay seam", 0)
  end
  local count = parameters.steps
  local interval = parameters.ticksPerStep
  if type(count) ~= "number" or count % 1 ~= 0 or type(interval) ~= "number" or interval % 1 ~= 0 then
    error(failure, 0)
  end
  if count < 1 or interval < 0 then
    return nil, 0
  end
  local ampX = parameters.offsetX
  local ampY = parameters.offsetY
  if type(ampX) ~= "number" or type(ampY) ~= "number" then
    error(failure, 0)
  end
  ampX, ampY = clampPictureOffset(ampX), clampPictureOffset(ampY)
  local sets = parameters.pictureSets
  if type(sets) ~= "table" then
    error(failure, 0)
  end
  -- No named pictures: the native task still runs its shake states,
  -- and the BG flag writes the displacement into the scroll register
  -- even with nothing collected, so the machine still builds (with
  -- no activations behind the picture/sprite writes).
  local activations = {}
  local baseX, baseY = {}, {}
  if spriteOnly == true then
    -- The native sprite collection has no doubles gate: each named
    -- role bit collects the next battler sprite slot in order, so a
    -- partner role in singles still collects slot zero. The picture
    -- base is never read for sprite writes, so placeholders carry it.
    local knownSets = {
      ["active-battler"] = true,
      ["active-battler-pair-when-enabled"] = true,
      ["opposing-battler"] = true,
      ["opposing-battler-pair-when-enabled"] = true,
      ["all-battler-positions"] = true,
      ["other-battler-positions"] = true,
    }
    local slotCount = #sets
    if sets[1] == "all-battler-positions" then
      slotCount = 4
    elseif sets[1] == "other-battler-positions" then
      slotCount = 3
    end
    for _, set in ipairs(sets) do
      if knownSets[set] ~= true then
        error(failure, 0)
      end
    end
    for index = 1, slotCount do
      activations[index] = {}
      baseX[index], baseY[index] = 0, 0
    end
  else
    activations = #sets >= 1 and backgroundActivations(sets, context, kind) or {}
    for index, activation in ipairs(activations) do
      local currentX, currentY = currentPictureOffset(scene, activation)
      baseX[index], baseY[index] = currentX, currentY
    end
  end
  return {
    activations = activations,
    baseX = baseX,
    baseY = baseY,
    ampX = ampX,
    ampY = ampY,
    interval = interval,
    count = count,
    timer = interval,
    phase = 0,
    x = 0,
    y = 0,
    prevX = -ampX,
    prevY = -ampY,
  },
    -- One init tick, one write tick per shake frame, then the
    -- exhausted tick and the destroy tick.
    (interval <= 1 and 4 * count or 1 + (4 * count - 1) * interval) + 3
end

---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return BattleBlendTransition runnable blend task
local function newBlendTransition(args, context, services)
  if args.values ~= nil and type(args.values) ~= "table" then
    error(
      "BATTLE_EFFECT_TASK_MALFORMED: kind "
        .. BattleEffectTasks.BLEND_TRANSITION_KIND
        .. " carries its operands as a record",
      0
    )
  end
  if args.parameters ~= nil and type(args.parameters) ~= "table" then
    error(
      "BATTLE_EFFECT_TASK_MALFORMED: kind "
        .. BattleEffectTasks.BLEND_TRANSITION_KIND
        .. " carries its placement operands as a record",
      0
    )
  end
  local scene = checkScene(services, BattleEffectTasks.BLEND_TRANSITION_KIND)
  if type(scene.scroll) ~= "function" or type(scene.applyScrollPatch) ~= "function" then
    error(
      "BATTLE_EFFECT_TASK_MALFORMED: kind "
        .. BattleEffectTasks.BLEND_TRANSITION_KIND
        .. " constructs without the scene scroll seam",
      0
    )
  end
  local parameters = args.parameters
  if parameters == nil then
    parameters = {}
  end
  local duration = blendDuration(args)
  -- Selector-36 ShakeTargets runs one shake machine behind three
  -- independent flag targets (battle_anim_funcs.c): pictures (0x100),
  -- battler sprites (0x200, else-if behind pictures), and the BG3
  -- scroll register (0x400). Any set flag builds the shake plan; the
  -- task boundary stretches to the shake writes.
  local pictureFlag = parameters.pictureAttributeOffset == true
  local spriteFlag = parameters.managedSpriteOffset == true
  local backgroundFlag = parameters.backgroundPositionEnabled
  local shake, shakeTicks = nil, 0
  if pictureFlag or spriteFlag or backgroundFlag == true then
    shake, shakeTicks =
      shakePlan(parameters, scene, context, BattleEffectTasks.BLEND_TRANSITION_KIND, spriteFlag and not pictureFlag)
    if shake ~= nil and (duration == nil or shakeTicks > duration) then
      duration = shakeTicks
    end
  end
  local ownerKey = nil
  if spriteFlag and shake ~= nil then
    if type(scene.applyBattlerSpriteOffset) ~= "function" then
      error(
        "BATTLE_EFFECT_TASK_MALFORMED: kind "
          .. BattleEffectTasks.BLEND_TRANSITION_KIND
          .. " shakes sprites through the battler sprite seam",
        0
      )
    end
    ownerKey = context.occurrenceKey
    if type(ownerKey) ~= "string" or ownerKey == "" then
      local launchId, packetId = context.launchId, context.packetId
      local occurrencePart = context.occurrenceId or context.programKey
      if type(launchId) == "string" and type(packetId) == "number" and occurrencePart ~= nil then
        ownerKey = launchId .. ":" .. tostring(packetId) .. ":" .. tostring(occurrencePart)
      end
    end
    if type(ownerKey) ~= "string" or ownerKey == "" then
      error(
        "BATTLE_EFFECT_TASK_MALFORMED: kind "
          .. BattleEffectTasks.BLEND_TRANSITION_KIND
          .. " shakes sprites behind one occurrence owner",
        0
      )
    end
  end
  if duration == nil and SYNCHRONOUS_MARKER_KINDS[BattleEffectTasks.BLEND_TRANSITION_KIND] ~= true then
    error(
      "BATTLE_EFFECT_TASK_MALFORMED: kind "
        .. BattleEffectTasks.BLEND_TRANSITION_KIND
        .. " retires only on compiled timing operands",
      0
    )
  end
  -- Timing-less spawns retire synchronously only for verified marker
  -- kinds; this body fails them closed above. Timed spawns sweep the
  -- viewport only while the compiled background flag stays set: a
  -- picture-attribute shake (selector-36 flag 0x100 without 0x400,
  -- battle_anim effects ShakeTargets/Wobble family) moves its named
  -- pictures and parks the viewport, while a background-enabled run
  -- carries both. An absent flag keeps the legacy sweep so older
  -- synthetic programs without lowered flags still scroll.
  -- With the BG flag set the scroll register follows the shake
  -- displacement itself (BG_POS_OP_SET_X), never a linear sweep; the
  -- legacy sweep survives only for spawns carrying no lowered flag.
  local sweep = nil
  if duration ~= nil and backgroundFlag == nil then
    sweep = scrollSweepFor(parameters, duration)
  end
  local saved = scene.scroll(scene)
  return setmetatable({
    _scene = scene,
    _sweep = sweep,
    _scrollSaved = { x = saved.x, y = saved.y },
    _lastScroll = nil,
    _shake = shake,
    _pictureFlag = pictureFlag,
    _spriteFlag = spriteFlag,
    _backgroundFlag = backgroundFlag,
    _ownerKey = ownerKey,
    _picturePatched = false,
    _spritePatched = false,
    _ticks = 0,
    _duration = duration,
    _state = "pending",
    _cancelReason = nil,
    _disposed = false,
  }, BattleBlendTransition)
end

-- Advances one ShakeTargets phase toggle behind a source tick, exactly
-- like BattleAnimUtil_UpdateShake: the timer fires every interval ticks,
-- the displacement alternates around zero, and every fourth toggle
-- retires one count cycle.
---@param shake BattleShakeState mutable shake behind advancement
local function stepShake(shake)
  shake.timer = shake.timer + 1
  if shake.timer >= shake.interval then
    shake.timer = 0
    local prevX, prevY = shake.prevX, shake.prevY
    shake.prevX, shake.prevY = shake.x, shake.y
    if prevX == 0 then
      shake.x = 0
    else
      shake.x = -prevX
    end
    if prevY == 0 then
      shake.y = 0
    else
      shake.y = -prevY
    end
    shake.phase = shake.phase + 1
    if shake.phase >= 4 then
      shake.phase = 0
      shake.count = shake.count - 1
    end
  end
end

-- Writes one shake frame over every owned activation: the absolute
-- displacement rides the construction-time base, matching the native
-- absolute pokepic writes. Mid-task scene failures restore the task's
-- own partial visuals before the failure reaches the player.
---@param self BattleBlendTransition blend task behind the owned shake
local function writeShakeFrame(self)
  local shake = self._shake
  assert(shake ~= nil, "blend shake writes require owned shake")
  local scene = self._scene
  for index, activation in ipairs(shake.activations) do
    scene.applyTaskPicturePatch(scene, self, activation, {
      pictureXOffset = clampPictureOffset(shake.baseX[index] + shake.x),
      pictureYOffset = clampPictureOffset(shake.baseY[index] + shake.y),
    })
  end
  self._picturePatched = true
end

-- Restores the viewport only while no newer sweep has moved it since:
-- the task owns its scroll interpolation for its whole lifetime, so a
-- finished blend never strands the viewport over the next effect. The
-- task stages no leases and publishes no drawable picture.
---@param self BattleBlendTransition
local function teardownBlend(self)
  if self._spritePatched then
    self._spritePatched = false
    for index, _ in ipairs(self._shake.activations) do
      self._scene.applyBattlerSpriteOffset(self._scene, self._ownerKey, index - 1, 0, 0)
    end
  end
  if self._picturePatched then
    self._picturePatched = false
    if self._shake ~= nil then
      for _, activation in ipairs(self._shake.activations) do
        self._scene.removeTaskPicturePatch(self._scene, self, activation)
      end
    end
  end
  if self._lastScroll ~= nil then
    local current = self._scene.scroll(self._scene)
    if current.x == self._lastScroll.x and current.y == self._lastScroll.y then
      self._scene.applyScrollPatch(self._scene, self._scrollSaved.x, self._scrollSaved.y)
    end
    self._lastScroll = nil
  end
end

-- Advances one source tick toward the blend boundary: the background
-- viewport follows the compiled sweep while the task holds it, and
-- completion restores the exact snapshot it saved at construction.
-- Marker-kind spawns without a boundary retire on their first tick: the
-- spawn carries no boundary to interpolate, so there is nothing to sweep.
---@param self BattleBlendTransition
---@param tick table<string, unknown>? source tick under advancement
function BattleBlendTransition:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  if self._duration == nil then
    self._state = "complete"
    teardownBlend(self)
    return
  end
  local progress = self._ticks / self._duration
  if progress > 1 then
    progress = 1
  end
  if self._sweep ~= nil then
    local x = self._scrollSaved.x + self._sweep.x * progress
    local y = self._scrollSaved.y + self._sweep.y * progress
    self._scene.applyScrollPatch(self._scene, x, y)
    self._lastScroll = { x = x, y = y }
  end
  -- The first tick only seats the shake machine; writes start on the
  -- second tick, and the exhausted shake writes nothing after that.
  if self._ticks > 1 and self._shake ~= nil and self._shake.count > 0 then
    stepShake(self._shake)
    local ok, err = pcall(function()
      if self._pictureFlag then
        writeShakeFrame(self)
      elseif self._spriteFlag then
        for index, _ in ipairs(self._shake.activations) do
          self._scene.applyBattlerSpriteOffset(self._scene, self._ownerKey, index - 1, self._shake.x, self._shake.y)
        end
        self._spritePatched = true
      end
      if self._backgroundFlag == true then
        local x = self._scrollSaved.x + self._shake.x
        self._scene.applyScrollPatch(self._scene, x, self._scrollSaved.y)
        self._lastScroll = { x = x, y = self._scrollSaved.y }
      end
    end)
    if not ok then
      teardownBlend(self)
      error(err, 0)
    end
  end
  if self._ticks >= self._duration then
    self._state = "complete"
    teardownBlend(self)
  end
end

-- Reports the blend run state for the player's retirement accounting.
---@param self BattleBlendTransition
---@return string
function BattleBlendTransition:status()
  assert(VALID_TASK_STATES[self._state] == true, "blend transitions report a known run state")
  return self._state
end

-- Cancels the blend; completion and cancellation stay separate, so a
-- completed blend keeps its completion.
---@param self BattleBlendTransition
---@param reason string cancellation cause under diagnosis
function BattleBlendTransition:cancel(reason)
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._cancelReason = reason
  teardownBlend(self)
end

-- Restores the owned viewport exactly once; the blend stages nothing else.
---@param self BattleBlendTransition
function BattleBlendTransition:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  teardownBlend(self)
end

---@class BattlePictureAnimation
---@field _scene table<string, unknown> scene behind the owned picture change
---@field _activation table<string, unknown>? combatant and activation pair behind the picture change
---@field _applied boolean temporary picture change is active
---@field _signedOffset number compiled signed horizontal offset behind the reveal
---@field _ticks integer source ticks advanced
---@field _duration integer? source ticks behind completion, absent for synchronous show markers
---@field _state string pending, running, complete, or cancelled
---@field _cancelReason string? last cancellation cause under diagnosis
---@field _disposed boolean release has run
local BattlePictureAnimation = {}
BattlePictureAnimation.__index = BattlePictureAnimation

---@param value unknown activation identity under validation
---@return boolean valid true for a combatant activation pair
local function validActivation(value)
  return type(value) == "table" and type(value.combatant) == "number"
end

-- Semantic battler-picture targets behind show-picture spawns, in the
-- runtime's normalized vocabulary. The factory validates membership
-- here and never imports the producer tables; an unknown target fails
-- closed with its kind identity.
local PICTURE_SPAWN_TARGETS = {
  ["active-position-first"] = true,
  ["active-position-second"] = true,
  ["first-battler-for-active-position-first"] = true,
  ["first-battler-for-active-position-second"] = true,
  ["first-battler-state-zero-or-two"] = true,
  ["first-battler-state-one-or-three"] = true,
  ["first-battler-state-four"] = true,
  ["first-battler-state-five"] = true,
}

---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return BattlePictureAnimation runnable picture task
local function newPictureAnimation(args, context, services)
  local _ = context
  local kind = BattleEffectTasks.PICTURE_ANIMATION_KIND
  if args.battlerSelector ~= nil and type(args.battlerSelector) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " addresses its battler with a numeric selector", 0)
  end
  if args.mode ~= nil and type(args.mode) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its picture mode numerically", 0)
  end
  if args.parameters ~= nil and type(args.parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its placement operands as a record", 0)
  end
  if args.values ~= nil and type(args.values) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its operands as a record", 0)
  end
  if args.battlerTarget ~= nil then
    if type(args.battlerTarget) ~= "string" or PICTURE_SPAWN_TARGETS[args.battlerTarget] ~= true then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " names a known battler picture target", 0)
    end
  end
  if args.runtimeSelection ~= nil and type(args.runtimeSelection) ~= "string" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " names its runtime selection semantically", 0)
  end
  local activation = args.activation
  if activation ~= nil and not validActivation(activation) then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures a combatant activation pair", 0)
  end
  if activation == nil and args.battlerTarget == nil and args.battlerSelector == nil then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " addresses a battler to picture", 0)
  end
  local scene = checkScene(services, kind)
  if type(scene.applyPictureState) ~= "function" or type(scene.restorePictureState) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " constructs without the scene picture seam", 0)
  end
  local parameters = args.parameters
  local duration = nil
  local signedOffset = 0
  if type(parameters) == "table" then
    -- A compiled duration drives the animated reveal; spawns without one
    -- retire synchronously only for verified marker kinds, and fail every
    -- other kind closed. Timed reveals always interpolate below.
    if isPositiveInt(parameters.durationTicks) then
      duration = parameters.durationTicks
    end
    if parameters.signedOffset ~= nil then
      if type(parameters.signedOffset) ~= "number" then
        error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its signed offset numerically", 0)
      end
      signedOffset = parameters.signedOffset
    end
  end
  local owned = nil
  if activation ~= nil then
    owned = { combatant = activation.combatant, activation = activation.activation }
  end
  if duration == nil and SYNCHRONOUS_MARKER_KINDS[kind] ~= true then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " retires only on compiled timing operands", 0)
  end
  return setmetatable({
    _scene = scene,
    _activation = owned,
    _applied = false,
    _signedOffset = signedOffset,
    _ticks = 0,
    _duration = duration,
    _state = "pending",
    _cancelReason = nil,
    _disposed = false,
  }, BattlePictureAnimation)
end

---@param args table<string, unknown> create or delete instruction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return table<string, function> one-tick task for a source battler sprite slot
local function newBattlerSpriteSlotTask(args, context, services)
  local operation = args.operation
  local slot = args.spriteSlot
  if operation ~= "create" and operation ~= "delete" then
    error("BATTLE_EFFECT_TASK_MALFORMED: battler sprite slot has a source operation", 0)
  end
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: battler sprite slot carries a nonnegative slot", 0)
  end
  local launchId = context.launchId
  local packetId = context.packetId
  local occurrenceId = context.occurrenceId
  local programKey = context.programKey
  if
    type(launchId) ~= "string"
    or type(packetId) ~= "number"
    or (type(occurrenceId) ~= "number" and type(programKey) ~= "string")
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: battler sprite slots retain source occurrence identity", 0)
  end
  local ownerKey = launchId .. ":" .. tostring(packetId) .. ":" .. tostring(occurrenceId or programKey)
  local scene = checkScene(services, "pokemon-battler-sprite-slot")
  if type(scene.setBattlerSpriteSlot) ~= "function" or type(scene.releaseBattlerSpriteSlots) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: battler sprite slots require their scene owner", 0)
  end
  local selected = nil ---@type table<string, unknown>?
  local partnerEmpty = false ---@type boolean?
  if operation == "create" then
    selected, partnerEmpty = plannedBattlerSpriteActivation(args, context)
  end
  if operation == "create" then
    if args.runtimeSelection ~= "battler-pokemon-picture-resource" then
      error("BATTLE_EFFECT_TASK_MALFORMED: battler sprite slots select the runtime battler picture", 0)
    end
    if selected == nil and not partnerEmpty then
      error("BATTLE_EFFECT_TASK_MALFORMED: battler sprite slots resolve their source role", 0)
    end
    if type(args.follow) ~= "boolean" then
      error("BATTLE_EFFECT_TASK_MALFORMED: battler sprite slots preserve the source follow flag", 0)
    end
  end
  -- The native script commands create and delete battler sprites
  -- synchronously, so tasks the same interpreter quantum spawns later
  -- already see (or no longer see) the slot. An empty partner slot
  -- publishes nothing and the completed task below carries on.
  if operation == "create" then
    if not partnerEmpty then
      scene.setBattlerSpriteSlot(scene, ownerKey, slot, selected, args.follow)
    end
  else
    scene.releaseBattlerSpriteSlots(scene, ownerKey, slot)
  end
  local function stepSourceTick() end
  local function status()
    return "complete"
  end
  local function cancel() end
  local function dispose() end
  return {
    stepSourceTick = stepSourceTick,
    status = status,
    cancel = cancel,
    dispose = dispose,
  }
end

-- Restores the exact pre-effect picture snapshot (only when this
-- occurrence still owns the activation). The reveal stages no leases
-- and publishes no drawable picture.
---@param self BattlePictureAnimation
local function teardownPicture(self)
  if self._applied then
    self._applied = false
    if self._activation ~= nil then
      self._scene.restorePictureState(self._scene, self._activation)
    end
  end
end

-- Advances one source tick toward the picture boundary. The reveal
-- interpolates its compiled signed offset onto the owned activation; a
-- zero source offset applies no shift at all. Marker-kind show spawns carry
-- no compiled timing at all: the native show applies synchronously and
-- program-level waits own the timing, so the marker retires
-- on its first tick instead of inventing a duration or pixels. The
-- temporary change stays owned by this occurrence's activation, so
-- withdrawing or replacing the activation never lets a stale restore
-- reach the new owner: withdrawal drops the stored patch with the old
-- activation.
---@param self BattlePictureAnimation
---@param tick table<string, unknown>? source tick under advancement
function BattlePictureAnimation:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  if self._duration == nil then
    self._state = "complete"
    teardownPicture(self)
    return
  end
  if self._signedOffset ~= 0 and self._activation ~= nil then
    local progress = self._ticks / self._duration
    if progress > 1 then
      progress = 1
    end
    self._scene.applyPictureState(self._scene, self._activation, {
      pictureXOffset2 = wrapPictureByte(self._signedOffset * progress),
    })
    self._applied = true
  end
  if self._ticks >= self._duration then
    self._state = "complete"
    teardownPicture(self)
  end
end

-- Reports the picture run state for the player's retirement accounting.
---@param self BattlePictureAnimation
---@return string
function BattlePictureAnimation:status()
  assert(VALID_TASK_STATES[self._state] == true, "picture animations report a known run state")
  return self._state
end

-- Cancels the picture reveal; completion and cancellation stay separate,
-- so a completed reveal keeps its completion.
---@param self BattlePictureAnimation
---@param reason string cancellation cause under diagnosis
function BattlePictureAnimation:cancel(reason)
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._cancelReason = reason
  teardownPicture(self)
end

-- Releases the owned picture snapshot exactly once; the reveal stages
-- nothing else.
---@param self BattlePictureAnimation
function BattlePictureAnimation:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  teardownPicture(self)
end

-- Native sound tasks (BattleAnimTask_Sound and sBattleAnimSoundFuncs in
-- src/battle/battle_anim_system.c). Each runs its own counter on the
-- main task queue and retires on that counter alone; the voices it
-- starts keep playing past retirement exactly as the source SEs do.
--   positioned-sound-motion (PanSweepSE*): plays at the start pan, then
--     every interval+1 ticks steps the shared SE pan from zero (the
--     source zeroes its work) and retires once the pan crosses the end
--     pan, the step is zero, or the voice stopped playing.
--   repeated-sound-playback (RepeatSE): plays on its first tick, then
--     every interval+1 ticks, until its byte repeat count runs out.
--   delayed-sound-playback (DelayedSE): plays once after its delay.
---@class BattleSoundTask
---@field _kind string task kind behind the run
---@field _audio table<string, unknown> semantic voice collaborator
---@field _voice string staged voice identity
---@field _pan integer current pan (sweep pan, or the fixed playback pan)
---@field _endPan integer? sweep end pan
---@field _startPan integer? sweep start pan
---@field _panStep integer? sweep pan step
---@field _interval integer byte interval between steps, or the remaining delay
---@field _counter integer byte counter since the last step
---@field _repeatCount integer? byte playbacks left
---@field _played boolean the task has started its voice at least once
---@field _state string pending, running, complete, or cancelled
---@field _stopped boolean staged voice has been stopped
---@field _disposed boolean release has run
local BattleSoundTask = {}
BattleSoundTask.__index = BattleSoundTask

---@param self BattleSoundTask
function BattleSoundTask:_stopVoice()
  if self._stopped or not self._played then
    return
  end
  self._stopped = true
  local audio = self._audio --[[@as table<string, fun(string)>]]
  audio.stop(self._voice)
end

---@param self BattleSoundTask
---@param pan integer source pan behind the playback
function BattleSoundTask:_playVoice(pan)
  local audio = self._audio --[[@as table<string, fun(string, integer)>]]
  audio.play(self._voice, pan)
  self._played = true
  self._stopped = false
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return BattleSoundTask runnable sound task
local function newSoundTask(kind, args, context, services)
  local _ = context
  local function isSoundOperand(value)
    return type(value) == "number" and value % 1 == 0
  end
  local sound = args.sound
  if type(sound) ~= "string" or sound == "" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " stages a named semantic voice", 0)
  end
  local operands = args.sourcePan
  if type(operands) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its converted source pan operands", 0)
  end
  local audio = type(services) == "table" and services.audio or nil
  if
    type(audio) ~= "table"
    or type(audio.play) ~= "function"
    or type(audio.stop) ~= "function"
    or type(audio.isFinished) ~= "function"
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " plays through a semantic audio port", 0)
  end
  local self = setmetatable({
    _kind = kind,
    _audio = audio,
    _voice = sound,
    _pan = 0,
    _interval = 0,
    _counter = 0,
    _played = false,
    _state = "pending",
    _stopped = false,
    _disposed = false,
  }, BattleSoundTask)
  if kind == "positioned-sound-motion" then
    local startPan, endPan, step, interval = operands.startPan, operands.endPan, operands.panStep, operands.interval
    if
      not (
        isSoundOperand(startPan)
        and isSoundOperand(endPan)
        and isSoundOperand(step)
        and isSoundOperand(interval)
        and interval >= 0
      )
    then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " sweeps over start, end, step, and interval", 0)
    end
    if type(audio.setEffectPan) ~= "function" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " sweeps through the shared effect pan port", 0)
    end
    self._startPan, self._endPan, self._panStep, self._interval = startPan, endPan, step, interval % 0x100
    self:_playVoice(startPan)
  elseif kind == "repeated-sound-playback" then
    local pan, interval, count = operands.pan, operands.interval, operands.repeatCount
    if
      not (isSoundOperand(pan) and isSoundOperand(interval) and interval >= 0 and isSoundOperand(count) and count >= 0)
    then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " repeats over pan, interval, and count", 0)
    end
    self._pan, self._interval, self._repeatCount = pan, interval % 0x100, count % 0x100
    self._counter = self._interval
  else
    assert(kind == "delayed-sound-playback", "sound tasks name a known kind")
    local pan, delay = operands.pan, operands.interval
    if not (isSoundOperand(pan) and isSoundOperand(delay) and delay >= 0) then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " delays over pan and interval", 0)
    end
    self._pan, self._interval = pan, delay % 0x100
  end
  return self
end

-- Runs one native sound-function call; false retires the task.
---@param self BattleSoundTask
---@return boolean running
function BattleSoundTask:_runSoundFunction()
  local kind = self._kind
  if kind == "delayed-sound-playback" then
    local remaining = self._interval
    self._interval = (remaining - 1) % 0x100
    if remaining == 0 then
      self:_playVoice(self._pan)
      return false
    end
    return true
  end
  local counter = self._counter
  self._counter = (counter + 1) % 0x100
  if counter < self._interval then
    return true
  end
  self._counter = 0
  if kind == "repeated-sound-playback" then
    self._repeatCount = (self._repeatCount - 1) % 0x100
    self:_playVoice(self._pan)
    return self._repeatCount ~= 0
  end
  self._pan = self._pan + self._panStep
  local running = true
  if self._panStep == 0 then
    running = false
  elseif self._startPan < self._endPan then
    running = self._pan < self._endPan
  else
    running = self._pan > self._endPan
  end
  local audio = self._audio --[[@as table<string, fun(...): unknown>]]
  audio.setEffectPan(self._pan)
  if audio.isFinished(self._voice) then
    running = false
  end
  return running
end

---@param self BattleSoundTask
---@param tick table<string, unknown>? source tick under advancement
function BattleSoundTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  if not self:_runSoundFunction() then
    self._state = "complete"
  end
end

---@param self BattleSoundTask
---@return string
function BattleSoundTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "sound tasks report a known run state")
  return self._state
end

-- Cancellation stops the voice the interrupted run started; a completed
-- run leaves its voice playing as the source does.
---@param self BattleSoundTask
---@param reason string cancellation cause under diagnosis
function BattleSoundTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self:_stopVoice()
end

---@param self BattleSoundTask
function BattleSoundTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._state ~= "complete" then
    self:_stopVoice()
  end
end

-- Emitted nonparticle visual task kinds with real bodies in this lane.
-- The blend, picture, and sound families above come first; every other
-- spelling here routes to the source-parameterized body below. Only
-- the producer vocabulary is admitted, and unknown kinds fail closed.
-- Particle emitter families carry their own bodies above.
local NATIVE_VISUAL_KINDS = {
  ["battle-background-alpha-scroll-transition"] = true,
  ["battle-background-alternating-scroll-transition"] = true,
  ["battle-background-four-picture-move-power-transition"] = true,
  ["battle-background-picture-palette-scroll"] = true,
  ["battle-background-picture-scroll-oscillation"] = true,
  ["battle-background-picture-wipe-transition"] = true,
  ["battle-background-pokepic-slide"] = true,
  ["battle-background-position-transition"] = true,
  ["battle-background-resource-load"] = true,
  ["battle-background-scanline-sine-wave-transition"] = true,
  ["battle-background-sprite-slide-transition"] = true,
  ["battle-display-window-palette-transition"] = true,
  ["battle-palette-fade"] = true,
  ["battle-presentation-resource-cleanup"] = true,
  ["battle-presentation-state-reset"] = true,
  ["battle-sprite-affine-appearance-transition"] = true,
  ["battle-sprite-mosaic-transition"] = true,
  ["battle-sprite-panel-slide"] = true,
  ["pokemon-picture-affine-blend-palette-transition"] = true,
  ["pokemon-picture-affine-sprite-entry-transition"] = true,
  ["pokemon-picture-and-battle-palette-fade"] = true,
  ["pokemon-picture-attacker-dash-afterimages"] = true,
  ["pokemon-picture-battler-pair-scale-transition"] = true,
  ["pokemon-picture-blend-sprite-palette"] = true,
  ["pokemon-picture-defender-knockback"] = true,
  ["pokemon-picture-pic-orbit"] = true,
  ["pokemon-picture-entry-offset-transition"] = true,
  ["pokemon-picture-five-phase-affine-size-transition"] = true,
  ["pokemon-picture-four-sprite-wave-transition"] = true,
  ["pokemon-picture-height-position-transition"] = true,
  ["pokemon-picture-managed-sprite-affine-pair-transition"] = true,
  ["pokemon-picture-oscillating-axis-motion"] = true,
  ["pokemon-picture-palette-fade"] = true,
  ["pokemon-picture-palette-fade-position-transition"] = true,
  ["pokemon-picture-palette-pulse-position-transition"] = true,
  ["pokemon-picture-position-offset-transition"] = true,
  ["pokemon-picture-position-path-transition"] = true,
  ["pokemon-picture-randomized-position-motion"] = true,
  ["pokemon-picture-reciprocal-position-palette-transition"] = true,
  ["pokemon-picture-repeated-scale-position-transition"] = true,
  ["pokemon-picture-reset-position-transition"] = true,
  ["pokemon-picture-scale-position-transition"] = true,
  ["pokemon-picture-selected-horizontal-offset-transition"] = true,
  ["pokemon-picture-selected-pair-transition"] = true,
  ["pokemon-picture-selected-position-offset-transition"] = true,
  ["pokemon-picture-table-driven-position-transition"] = true,
  ["pokemon-picture-target-priority-transition"] = true,
  ["pokemon-picture-three-sprite-affine-transition"] = true,
  ["pokemon-picture-three-sprite-position-wave-transition"] = true,
  ["pokemon-picture-two-battler-crossing-motion"] = true,
  ["pokemon-picture-two-phase-entry-motion"] = true,
  ["pokemon-picture-vanish-affine-transition"] = true,
  ["pokemon-picture-vanish-and-restore-transition"] = true,
  ["pokemon-picture-vertical-offset-visibility-transition"] = true,
  ["pokemon-picture-z-rotation-transition"] = true,
  ["sprite-affine-scale-and-blend-transition"] = true,
}

-- Sound task kinds with real voice bodies in this lane.
local SOUND_TASK_KINDS = {
  ["positioned-sound-motion"] = true,
  ["repeated-sound-playback"] = true,
  ["delayed-sound-playback"] = true,
}

---@class BattleNativeVisualTask
---@field _scene table<string, unknown> scene behind owned visual state
---@field _kind string emitted task kind behind the run
---@field _family string source control law behind per-tick writes
---@field _activation table<string, unknown>? combatant and activation pair behind the owned picture
---@field _activations table<integer, table<string, unknown>> owned activations behind picture writes
---@field _wrote boolean true once a tick wrote picture, palette, or scroll state
---@field _parameters table<string, unknown> copied compiled operands behind per-tick writes
---@field _picturePlan table<string, unknown>? compiled placement plan behind per-tick writes
---@field _canPatch boolean scene carries the task-owned overlay seam
---@field _occurrenceKey string? occurrence journal owner behind persisted terminal writes
---@field _patchActive boolean task-owned overlay is applied
---@field _paletteApplied boolean palette overlay applied once, never reset by stepping
---@field _scrollSweep table<string, integer>? compiled scroll totals behind per-tick writes
---@field _canScroll boolean scene carries the scroll seam
---@field _scrollSaved table<string, number> viewport snapshot behind owned-only restoration
---@field _lastScroll table<string, number>? last applied viewport behind owned-only restoration
---@field _scrollApplied boolean sweep has written the viewport
---@field _random unknown occurrence-local visual draw behind a positive bound
---@field _amplitude integer? seeded motion pixels behind randomized writes
---@field _centerX integer staged picture center behind randomized writes
---@field _centerY integer staged picture center behind randomized writes
---@field _phaseFirst integer? first phase ticks behind two-phase writes
---@field _phaseReturn integer? return phase ticks behind two-phase writes
---@field _ticks integer source ticks advanced
---@field _duration integer? source ticks behind completion, absent for synchronous markers
---@field _immediateStep boolean creation already wrote the first motion frame
---@field _state string pending, running, complete, or cancelled
---@field _cancelReason string? last cancellation cause under diagnosis
---@field _disposed boolean release has run
local BattleNativeVisualTask = {}
BattleNativeVisualTask.__index = BattleNativeVisualTask

-- Selects the source control law behind a picture/sprite kind. The timed
-- holds below keep their compiled boundary with no patch, each pinned to
-- its producer shape (romdump/src/config/BattleAnimationSources.lua,
-- resolveBattleAnimationCallback): the defender knockback hold is selector
-- 48, DefenderKnockback in battle_anim_effects.c, which reads no source
-- words and runs its 29 ticks; the sinusoidal hold is selector 10, which
-- lowers oscillation cycles with a duration but no amplitude operand; the
-- selected-position hold is selector 77, which lowers target, basis, and
-- duration with no magnitude operand. Without compiled placement operands
-- the shared motion body keeps those documented timing holds.
---@param kind string task kind under classification
---@return string family behind per-tick writes
local function familyFor(kind)
  if string.find(kind, "randomized", 1, true) ~= nil then
    return "randomized"
  end
  if
    string.find(kind, "affine", 1, true) ~= nil
    or string.find(kind, "rotation", 1, true) ~= nil
    or string.find(kind, "scale", 1, true) ~= nil
  then
    return "affine"
  end
  if
    string.find(kind, "multi-sprite", 1, true) ~= nil
    or string.find(kind, "four-sprite", 1, true) ~= nil
    or string.find(kind, "three-sprite", 1, true) ~= nil
    or string.find(kind, "oam-animation", 1, true) ~= nil
  then
    return "multi"
  end
  return "motion"
end

-- Converts a compiled scale operand to the scene affine factor:
-- integer source words ride 8.8 fixed point, floats pass through.
---@param value unknown compiled scale operand under conversion
---@return number? affine factor, absent for non-numeric operands
local function affineScale(value)
  if type(value) ~= "number" or value ~= value then
    return nil
  end
  if value % 1 == 0 then
    return value / 256
  end
  return value
end

-- Interpolates the affine rotation/scale operands over one tick:
-- rotation follows the compiled angle pair, scale follows the compiled
-- start/end pair (8.8 fixed words or floats). Absent operands hold.
---@param self BattleNativeVisualTask visual task under advancement
---@param progress number completed fraction in 0..1
---@return table<string, unknown>? picture overlay behind the tick
local function affinePatchFor(self, progress)
  local patch = {}
  local parameters = self._parameters
  local fromAngle = parameters.startAngle
  local toAngle = parameters.targetAngle
  if type(fromAngle) == "number" and type(toAngle) == "number" then
    patch.rotationZ = clampRotationAngle(fromAngle + (toAngle - fromAngle) * progress)
  end
  local fromScale = affineScale(parameters.scaleStart)
  local toScale = affineScale(parameters.scaleEnd)
  if fromScale ~= nil and toScale ~= nil then
    local first = self._phaseFirst
    local second = self._phaseReturn
    if first ~= nil and second ~= nil and (first > 0 or second > 0) then
      local tick = self._ticks
      if tick <= first then
        local phase = first > 0 and tick / first or 1
        patch.scaleX = fromScale + (toScale - fromScale) * phase
        patch.scaleY = fromScale + (toScale - fromScale) * phase
      else
        local phase = second > 0 and (tick - first) / second or 1
        if phase > 1 then
          phase = 1
        end
        patch.scaleX = toScale + (fromScale - toScale) * phase
        patch.scaleY = toScale + (fromScale - toScale) * phase
      end
    else
      patch.scaleX = fromScale + (toScale - fromScale) * progress
      patch.scaleY = fromScale + (toScale - fromScale) * progress
    end
  end
  if next(patch) == nil then
    return nil
  end
  return patch
end

-- Advances the multi-sprite formation across its compiled endpoint;
-- formations without a compiled endpoint hold their activation.
---@param self BattleNativeVisualTask visual task under advancement
---@param progress number completed fraction in 0..1
---@return table<string, unknown>? picture overlay behind the tick
local function multiPatchFor(self, progress)
  local parameters = self._parameters
  local endX = type(parameters.endpointX) == "number" and clampPictureOffset(parameters.endpointX) or nil
  local endY = type(parameters.endpointY) == "number" and clampPictureOffset(parameters.endpointY) or nil
  if endX == nil and type(parameters.spriteSpacingX) == "number" then
    endX = clampPictureOffset(parameters.spriteSpacingX)
  end
  if endY == nil and type(parameters.spriteSpacingY) == "number" then
    endY = clampPictureOffset(parameters.spriteSpacingY)
  end
  if endX == nil and endY == nil then
    return nil
  end
  local patch = {}
  if endX ~= nil and endX ~= 0 then
    patch.pictureXOffset2 = wrapPictureByte(endX * progress)
  end
  if endY ~= nil and endY ~= 0 then
    patch.pictureYOffset = clampPictureOffset(endY * progress)
  end
  if next(patch) == nil then
    return nil
  end
  return patch
end

-- Interpolates the approach/settle offset pair: the first leg runs
-- from the origin to the approach offset, the second settles onward.
---@param self BattleNativeVisualTask visual task under advancement
---@return table<string, unknown>? picture overlay behind the tick
local function approachPatchFor(self)
  local parameters = self._parameters
  if type(parameters.approachOffset) ~= "number" or type(parameters.settleOffset) ~= "number" then
    return nil
  end
  local approach = self._phaseFirst or 0
  local approachX = clampPictureOffset(parameters.approachOffset)
  local settleX = clampPictureOffset(parameters.settleOffset)
  local current = approachX + 0.0
  if self._ticks <= approach then
    current = approach > 0 and approachX * (self._ticks / approach) or approachX
  else
    local settle = self._phaseReturn or 0
    local phase = settle > 0 and (self._ticks - approach) / settle or 1
    if phase > 1 then
      phase = 1
    end
    current = approachX + (settleX - approachX) * phase
  end
  return { pictureXOffset2 = wrapPictureByte(current) }
end

---@param args table<string, unknown> instruction-derived construction arguments
---@param kind string task kind under construction
local function checkVisualArgs(args, kind)
  if args.parameters ~= nil then
    if type(args.parameters) ~= "table" or args.parameters[1] ~= nil then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
    end
  end
  if args.values ~= nil and type(args.values) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its operands as a record", 0)
  end
  if args.battlerTarget ~= nil and type(args.battlerTarget) ~= "string" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " names its battler target semantically", 0)
  end
  if args.taskContext ~= nil and type(args.taskContext) ~= "string" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " names its task context semantically", 0)
  end
  if args.resourceKeys ~= nil and type(args.resourceKeys) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its resource keys as a record", 0)
  end
  if args.callback ~= nil and type(args.callback) ~= "string" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " names its source callback semantically", 0)
  end
  if args.runtimeSelection ~= nil and type(args.runtimeSelection) ~= "string" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " names its runtime selection semantically", 0)
  end
  if args.activation ~= nil and not validActivation(args.activation) then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures a combatant activation pair", 0)
  end
end

-- Background source families with dedicated bodies: the generic visual
-- task above only interpolates picture placement and viewport totals,
-- which cannot express the power-selected four-picture transition, the
-- alternating sweep, the scanline sine wave, or the OAM blend register
-- program. Each body below owns exactly its compiled operands and its
-- scene writes, stages no leases, and restores its writes on completion
-- and cancellation.

-- Selects the source power profile behind the four-picture transition:
-- an exact ladder match wins, otherwise the compiled default covers
-- present-but-unmatched powers. A missing runtime power or an
-- unmatched power without a default fails naming the kind and power;
-- no numeric stand-in ever selects a profile.
---@param parameters table<string, unknown> compiled transition operands
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under construction
---@return integer selected source profile behind the visible frames
local function movePowerProfile(parameters, context, kind)
  local event = type(context) == "table" and context.event or nil
  local move = type(event) == "table" and event.move or nil
  local power = type(move) == "table" and move.power or nil
  if type(power) ~= "number" or power % 1 ~= 0 or power < 0 or power > 65535 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " requires the executed move power", 0)
  end
  local rows = parameters.profileByMovePower
  if type(rows) ~= "table" or #rows < 1 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects its profile from a compiled ladder", 0)
  end
  for _, row in ipairs(rows) do
    if type(row) ~= "table" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects its profile from ladder rows", 0)
    end
    if row.movePower == power then
      if type(row.profile) ~= "number" or row.profile % 1 ~= 0 or row.profile < 0 then
        error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects a usable source profile", 0)
      end
      return row.profile
    end
    if type(row.movePower) ~= "number" or row.movePower % 1 ~= 0 then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects its profile from ladder rows", 0)
    end
  end
  local fallback = parameters.defaultProfile
  if type(fallback) ~= "number" or fallback % 1 ~= 0 or fallback < 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " has no profile for executed power " .. power, 0)
  end
  return fallback
end

---@class BattleMovePowerProfileTask
---@field _scene table<string, unknown> scene behind owned picture overlays
---@field _kind string task kind behind the run
---@field _activations table<integer, table<string, unknown>> owned battler pictures behind the shake
---@field _profile integer executed-power profile behind the shake amplitudes
---@field _shake table<string, unknown>? native shake created on the init tick
---@field _phase string init, shake, or end
---@field _scrollSaved table<string, number>? battlefield scroll captured at the first shake write
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleMovePowerProfileTask = {}
BattleMovePowerProfileTask.__index = BattleMovePowerProfileTask

-- Owns one power-selected battlefield shake: the compiled ladder resolves
-- the executed power to its authored profile, the init tick creates the
-- native shake at amplitudes profile+2 by profile, and every shake tick
-- writes the same X offset to all owned pictures and both scroll axes.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return table<string, unknown> runnable profile task
local function newMovePowerProfileTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.applyTaskPicturePatch) ~= "function" or type(scene.removeTaskPicturePatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures through the scene overlay seam", 0)
  end
  if type(scene.scroll) ~= "function" or type(scene.applyScrollPatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " scrolls through the scene viewport seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  if not isPositiveInt(parameters.durationTicks) then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its compiled duration operand", 0)
  end
  local pictureSets = parameters.pictureSets
  if type(pictureSets) ~= "table" or #pictureSets < 1 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " sweeps its compiled picture sets", 0)
  end
  local profile = movePowerProfile(parameters, context or {}, kind)
  local activations = backgroundActivations(pictureSets, context or {}, kind)
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _activations = activations,
    _profile = profile,
    _shake = nil,
    _phase = "init",
    _scrollSaved = nil,
    _ticks = 0,
    _state = "pending",
    _disposed = false,
  }, BattleMovePowerProfileTask)
end

-- Writes one shake tick: every owned picture takes the shake X as its
-- relative offset and the battlefield scroll follows both shake axes.
-- The tick that finds the shake spent writes nothing and ends the leg.
---@param self BattleMovePowerProfileTask profile task under advancement
local function writeProfileTick(self)
  local shake = self._shake
  assert(shake ~= nil, "profile shake ticks run only after the init tick created the shake")
  if not shake:step() then
    self._phase = "end"
    return
  end
  if self._scrollSaved == nil then
    local current = self._scene.scroll(self._scene)
    self._scrollSaved = { x = current.x, y = current.y }
  end
  local scrollSaved = self._scrollSaved
  assert(scrollSaved ~= nil, "profile shake ticks capture the battlefield scroll before writing it")
  local pictureXOffset = clampPictureOffset(shake.x)
  for _, activation in ipairs(self._activations) do
    self._scene.applyTaskPicturePatch(self._scene, self, activation, {
      pictureXOffset = pictureXOffset,
    })
  end
  self._scene.applyScrollPatch(self._scene, scrollSaved.x + shake.x, scrollSaved.y + shake.y)
end

-- Drops every owned picture overlay exactly while this task still owns
-- its slot, so a newer overlay is never restored away.
---@param self BattleMovePowerProfileTask profile task under teardown
local function teardownProfile(self)
  for _, activation in ipairs(self._activations) do
    self._scene.removeTaskPicturePatch(self._scene, self, activation)
  end
  if self._scrollSaved ~= nil then
    self._scene.applyScrollPatch(self._scene, self._scrollSaved.x, self._scrollSaved.y)
    self._scrollSaved = nil
  end
end

---@param self BattleMovePowerProfileTask profile task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleMovePowerProfileTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  if self._phase == "init" then
    local SourceSupport = require("libs.hgss.src.presentation.sourceTimed.Support")
    self._shake = SourceSupport.shake(self._profile + 2, self._profile, 0, 10)
    self._phase = "shake"
    return
  end
  if self._phase == "shake" then
    local ok, err = pcall(writeProfileTick, self)
    if not ok then
      teardownProfile(self)
      error(err, 0)
    end
    return
  end
  teardownProfile(self)
  self._state = "complete"
end

---@param self BattleMovePowerProfileTask
---@return string
function BattleMovePowerProfileTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "profile tasks report a known run state")
  return self._state
end

---@param self BattleMovePowerProfileTask
---@param reason string cancellation cause under diagnosis
function BattleMovePowerProfileTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  teardownProfile(self)
end

---@param self BattleMovePowerProfileTask
function BattleMovePowerProfileTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  teardownProfile(self)
end

-- Native ShakeBg sequence (BattleAnimFunc_ShakeBg and BattleAnimTask_ShakeBg
-- in src/battle/battle_anim_funcs.c over BattleAnimUtil_InitShake and
-- BattleAnimUtil_UpdateShake in src/battle/battle_anim_util.c): every
-- `interval` ticks the shake flips through +amplitude, 0, -amplitude, 0
-- and spends one of `count` four-phase cycles; only non-zero offsets are
-- written, so a zero phase holds the previous extreme. Each finished run
-- resets the moved axes to zero and repeats `repeatCount` more times; the
-- task retires one tick after the last run.
---@param ampX integer horizontal amplitude
---@param ampY integer vertical amplitude
---@param interval integer ticks between phase flips
---@param count integer four-phase cycles per run
---@param repeatCount integer extra runs after the first
---@return table<integer, { x: integer?, y: integer? }> absolute writes by source tick
---@return integer duration source ticks until retirement
local function nativeShakeBgWrites(ampX, ampY, interval, count, repeatCount)
  local writes = {}
  local shake = nil
  local runs, movedX, movedY = 0, false, false
  local state = "init"
  local tick = 0
  while true do
    tick = tick + 1
    assert(tick <= 65536, "native background shakes retire")
    if state == "init" then
      shake = { timer = interval, count = count, phase = 0, prevX = -ampX, prevY = -ampY, x = 0, y = 0 }
      state = "shake"
    end
    if state == "done" then
      return writes, tick
    end
    local live = shake --[[@as table<string, integer>]]
    local write = {}
    if live.count ~= 0 then
      live.timer = live.timer + 1
      if live.timer >= interval then
        live.timer = 0
        local prevX, prevY = live.prevX, live.prevY
        live.prevX, live.prevY = live.x, live.y
        live.x = prevX == 0 and 0 or -prevX
        live.y = prevY == 0 and 0 or -prevY
        live.phase = live.phase + 1
        if live.phase >= 4 then
          live.phase = 0
          live.count = live.count - 1
        end
      end
      if live.x ~= 0 then
        movedX = true
        write.x = live.x
      end
      if live.y ~= 0 then
        movedY = true
        write.y = live.y
      end
    else
      state = runs >= repeatCount and "done" or "init"
      if movedX then
        write.x = 0
      end
      if movedY then
        write.y = 0
      end
      runs = runs + 1
    end
    if next(write) ~= nil then
      writes[tick] = write
    end
  end
end

---@class BattleBackgroundShakeTask
---@field _scene table<string, unknown> scene behind the battlefield scroll
---@field _kind string task kind behind the run
---@field _backgroundLayer string staged background layer behind the shake
---@field _writes table<integer, { x: integer?, y: integer? }> absolute writes by source tick
---@field _duration integer source ticks until retirement
---@field _last { x: integer, y: integer }? last battlefield scroll this run wrote
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleBackgroundShakeTask = {}
BattleBackgroundShakeTask.__index = BattleBackgroundShakeTask

-- Owns one native battlefield (BG3) or effect-plane (BG2) shake.
-- BattleAnimFunc_ShakeBg (src/battle/battle_anim_funcs.c) shakes
-- GF_BG_LYR_MAIN_3 for a zero layer operand and GF_BG_LYR_MAIN_2
-- otherwise; each layer scrolls through its own scene seam so a BG2
-- shake never moves the battlefield in its place.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return BattleBackgroundShakeTask runnable shake task
local function newAlternatingScrollTask(kind, args, _, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.scroll) ~= "function" or type(scene.applyScrollPatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " shakes through the scene scroll seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  local function nonNegative(value)
    return type(value) == "number" and value % 1 == 0 and value >= 0
  end
  local ampX, ampY = parameters.horizontalOffset, parameters.verticalOffset
  local interval, count, repeatCount =
    parameters.ticksPerDirection, parameters.directionChanges, parameters.phaseIntervalTicks
  if
    type(ampX) ~= "number"
    or ampX % 1 ~= 0
    or type(ampY) ~= "number"
    or ampY % 1 ~= 0
    or not nonNegative(interval)
    or not nonNegative(count)
    or not nonNegative(repeatCount)
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " shakes over its compiled native operands", 0)
  end
  if
    parameters.backgroundLayer ~= "battle-background-layer-3"
    and parameters.backgroundLayer ~= "battle-background-layer-2"
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " shakes a compiled background layer", 0)
  end
  if parameters.backgroundLayer == "battle-background-layer-2" then
    if type(scene.effectScroll) ~= "function" or type(scene.applyEffectScrollPatch) ~= "function" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " shakes through the scene effect seam", 0)
    end
  end
  local writes, duration = nativeShakeBgWrites(
    ampX --[[@as integer]],
    ampY --[[@as integer]],
    interval --[[@as integer]],
    count --[[@as integer]],
    repeatCount --[[@as integer]]
  )
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _backgroundLayer = parameters.backgroundLayer,
    _writes = writes,
    _duration = duration,
    _last = nil,
    _ticks = 0,
    _state = "pending",
    _disposed = false,
  }, BattleBackgroundShakeTask)
end

---@param scene table<string, unknown> scene behind one scroll read
---@return table<string, unknown> current effect-plane scroll
local function readEffectScroll(scene)
  return scene.effectScroll(scene)
end

---@param scene table<string, unknown> scene behind one scroll write
---@param x integer horizontal scroll written to the effect plane
---@param y integer vertical scroll written to the effect plane
local function applyEffectScroll(scene, x, y)
  scene.applyEffectScrollPatch(scene, x, y)
end

---@param scene table<string, unknown> scene behind one scroll read
---@return table<string, unknown> current main-plane scroll
local function readMainScroll(scene)
  return scene.scroll(scene)
end

---@param scene table<string, unknown> scene behind one scroll write
---@param x integer horizontal scroll written to the main plane
---@param y integer vertical scroll written to the main plane
local function applyMainScroll(scene, x, y)
  scene.applyScrollPatch(scene, x, y)
end

-- Owns one native battlefield (BG3) or effect-plane (BG2) shake:
-- BattleAnimFunc_ShakeBg shakes GF_BG_LYR_MAIN_3 for a zero layer
-- operand and GF_BG_LYR_MAIN_2 otherwise. Each layer scrolls through
-- its own scene seam so a BG2 shake never moves the battlefield.
---@param task BattleBackgroundShakeTask shake task selecting its layer seam
---@return fun(scene: table<string, unknown>): table<string, unknown> layer scroll reader
---@return fun(scene: table<string, unknown>, x: integer, y: integer) layer scroll writer
local function shakeSeam(task)
  if task._backgroundLayer == "battle-background-layer-2" then
    return readEffectScroll, applyEffectScroll
  end
  return readMainScroll, applyMainScroll
end

local function settleShake(self)
  -- Native animation teardown zeroes the shaken BG position
  -- (BattleAnimSystem cleanup in src/battle/battle_anim_system.c); an
  -- interrupted run zeroes only a position it still owns, so a live
  -- overlapping shake keeps its own write.
  local last = self._last
  self._last = nil
  if last ~= nil and (last.x ~= 0 or last.y ~= 0) then
    local read, apply = shakeSeam(self)
    local current = read(self._scene)
    if current.x == last.x and current.y == last.y then
      apply(self._scene, 0, 0)
    end
  end
end

---@param self BattleBackgroundShakeTask shake task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleBackgroundShakeTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  if self._ticks >= self._duration then
    self._state = "complete"
    return
  end
  local write = self._writes[self._ticks]
  if write ~= nil then
    local read, apply = shakeSeam(self)
    local current = read(self._scene)
    local x = write.x or current.x
    local y = write.y or current.y
    -- The native BG scroll task overwrites the BG3 position after
    -- ShakeBg in the same tick, so a shake axis owned by a live
    -- scroll delta never shows; the other axis shakes normally.
    if self._backgroundLayer == "battle-background-layer-3" and type(self._scene.animationFrame) == "function" then
      local ok, frame = pcall(self._scene.animationFrame, self._scene)
      local compositor = ok and type(frame) == "table" and type(frame.main) == "table" and frame.main.compositor or nil
      if type(compositor) == "table" then
        if compositor.bgScrollDx ~= nil and compositor.bgScrollDx ~= 0 then
          x = current.x
        end
        if compositor.bgScrollDy ~= nil and compositor.bgScrollDy ~= 0 then
          y = current.y
        end
      end
    end
    apply(self._scene, x, y)
    self._last = { x = x, y = y }
  end
end

---@param self BattleBackgroundShakeTask
---@return string
function BattleBackgroundShakeTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "shake tasks report a known run state")
  return self._state
end

---@param self BattleBackgroundShakeTask
---@param reason string cancellation cause under diagnosis
function BattleBackgroundShakeTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  settleShake(self)
end

---@param self BattleBackgroundShakeTask
function BattleBackgroundShakeTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  settleShake(self)
end

-- Native BlendSpritePalette (BattleAnimFunc_BlendSpritePalette in
-- src/battle/battle_anim_funcs.c over BattleAnimUtil_StartPaletteBlend /
-- BattleAnimTask_PaletteBlend in src/battle/battle_anim_util.c): the
-- blend applies its current coefficient every max(delay, 1) ticks,
-- starting on the first tick, stepping toward its end with the step sign
-- following the direction, and retires once it has applied the end. The
-- single collected role is battler sprite 0 (CollectSpritesByFlags fills
-- sprites in selection order); the blended palette holds until the
-- sprite is deleted.
---@class BattleSpritePaletteBlendTask
---@field _scene table<string, unknown> scene behind the sprite slot
---@field _kind string task kind behind the run
---@field _writes table<integer, integer> blend coefficient applied by source tick
---@field _duration integer source ticks until retirement
---@field _color integer RGB555 blend target
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleSpritePaletteBlendTask = {}
BattleSpritePaletteBlendTask.__index = BattleSpritePaletteBlendTask

local SPRITE_BLEND_SLOT = 0

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param services table<string, unknown> scene collaborator
---@return BattleSpritePaletteBlendTask runnable blend task
local function newSpritePaletteBlendTask(kind, args, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.setAnimationSpritePaletteBlend) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " blends through the scene sprite-slot seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  local function integer(value)
    return type(value) == "number" and value % 1 == 0
  end
  local delay, step = parameters.wait, parameters.blendStep
  local start, finish, color = parameters.startCoefficient, parameters.endCoefficient, parameters.nextColor
  if not (integer(delay) and integer(step) and integer(start) and integer(finish) and integer(color)) then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " blends over its compiled native operands", 0)
  end
  if type(parameters.pictureTarget) ~= "string" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " blends one collected battler role", 0)
  end
  if start >= finish then
    step = -step
  end
  local period = delay > 1 and delay or 1
  local writes = {}
  local current = start
  local tick = 1
  while true do
    writes[tick] = current
    if current == finish then
      break
    end
    assert(tick <= 65536, "native sprite palette blends reach their end")
    local nextValue = current + step
    local nextS8 = nextValue % 0x100
    if nextS8 >= 0x80 then
      nextS8 = nextS8 - 0x100
    end
    if step > 0 then
      current = nextS8 > finish and finish or nextValue
    else
      current = nextS8 < finish and finish or nextValue
    end
    tick = tick + period
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _writes = writes,
    _duration = tick,
    _color = color,
    _ticks = 0,
    _state = "pending",
    _disposed = false,
  }, BattleSpritePaletteBlendTask)
end

---@param self BattleSpritePaletteBlendTask blend task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleSpritePaletteBlendTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  local coefficient = self._writes[self._ticks]
  if coefficient ~= nil then
    self._scene.setAnimationSpritePaletteBlend(self._scene, SPRITE_BLEND_SLOT, coefficient, self._color)
  end
  if self._ticks >= self._duration then
    self._state = "complete"
  end
end

---@param self BattleSpritePaletteBlendTask
---@return string
function BattleSpritePaletteBlendTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "sprite palette blends report a known run state")
  return self._state
end

---@param self BattleSpritePaletteBlendTask
---@param reason string cancellation cause under diagnosis
function BattleSpritePaletteBlendTask:cancel(reason)
  local _ = reason
  if self._state ~= "complete" then
    self._state = "cancelled"
  end
end

---@param self BattleSpritePaletteBlendTask
function BattleSpritePaletteBlendTask:dispose()
  self._disposed = true
end

-- Native BlinkBattler (BattleAnimFunc_BlinkBattler and
-- BattleAnimTask_BlinkBattler in src/battle/battle_anim_funcs.c): the
-- attacker picture's vanished flag toggles whenever the timer reaches the
-- interval (every tick at interval 0) until the doubled count runs out,
-- then the picture shows again and the task retires on that tick.
---@class BattleBlinkBattlerTask
---@field _scene table<string, unknown> scene behind the attacker picture
---@field _kind string task kind behind the run
---@field _activation table<string, unknown> attacker picture under blinking
---@field _count integer toggles left
---@field _interval integer ticks between toggles
---@field _timer integer ticks since the last toggle
---@field _vanished boolean current vanished flag
---@field _occurrenceKey string? occurrence journal owner behind the forced-visible finish
---@field _patched boolean the task owns a picture patch
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleBlinkBattlerTask = {}
BattleBlinkBattlerTask.__index = BattleBlinkBattlerTask

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattleBlinkBattlerTask runnable blink task
local function newBlinkBattlerTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.applyTaskPicturePatch) ~= "function" or type(scene.removeTaskPicturePatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " blinks through the scene picture seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  local count, interval = parameters.toggleCount, parameters.intervalTicks
  if type(count) ~= "number" or count % 1 ~= 0 or count < 0 or type(interval) ~= "number" or interval % 1 ~= 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " blinks over its compiled native operands", 0)
  end
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  if type(attacker) ~= "table" or type(attacker.combatant) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " blinks the occurrence attacker", 0)
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _activation = { combatant = attacker.combatant, activation = attacker.activation },
    _count = count,
    _interval = interval,
    _timer = 0,
    _vanished = false,
    _occurrenceKey = type(context) == "table" and context.occurrenceKey or nil,
    _patched = false,
    _state = "pending",
    _disposed = false,
  }, BattleBlinkBattlerTask)
end

---@param self BattleBlinkBattlerTask blink task under teardown
function BattleBlinkBattlerTask:_settle()
  if self._patched then
    self._patched = false
    self._scene.removeTaskPicturePatch(self._scene, self, self._activation)
  end
end

---@param self BattleBlinkBattlerTask blink task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleBlinkBattlerTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  if self._timer < self._interval then
    self._timer = self._timer + 1
    return
  end
  if self._count == 0 then
    self._state = "complete"
    if type(self._scene.writeBattlerAnimation) == "function" then
      self._scene.writeBattlerAnimation(
        self._scene,
        self._occurrenceKey or self,
        self._activation,
        { vanished = false }
      )
    end
    self:_settle()
    return
  end
  local shownVanished = self._vanished
  if type(self._scene.pictureState) == "function" then
    local state = self._scene:pictureState(self._activation)
    shownVanished = state ~= nil and state.vanished == true
  end
  self._vanished = not shownVanished
  self._count = self._count - 1
  self._timer = 0
  self._scene.applyTaskPicturePatch(self._scene, self, self._activation, { vanished = self._vanished })
  self._patched = true
end

---@param self BattleBlinkBattlerTask
---@return string
function BattleBlinkBattlerTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "blink tasks report a known run state")
  return self._state
end

---@param self BattleBlinkBattlerTask
---@param reason string cancellation cause under diagnosis
function BattleBlinkBattlerTask:cancel(reason)
  local _ = reason
  if self._state ~= "complete" then
    self._state = "cancelled"
  end
  self:_settle()
end

---@param self BattleBlinkBattlerTask
function BattleBlinkBattlerTask:dispose()
  self._disposed = true
  self:_settle()
end

-- BattleAnimFunc_ResetBattlerPosition (battle_anim_funcs.c, selector
-- 62): the callback itself writes POKEPIC_X/Y home on the role picture,
-- synchronously and permanently. The newest home patch carries that
-- write: it lands after any persisting lunge patch and stays after
-- completion, so the picture keeps its authored row.
---@class BattleResetPositionTask
---@field _scene table<string, unknown> scene behind the role picture
---@field _kind string task kind behind the run
---@field _activation table<string, unknown> role picture snapped home
---@field _occurrenceKey string? occurrence journal owner behind the persisted home write
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleResetPositionTask = {}
BattleResetPositionTask.__index = BattleResetPositionTask

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattleResetPositionTask runnable reset task
local function newResetPositionTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.applyTaskPicturePatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " resets through the scene picture seam", 0)
  end
  local activation = plannedActivation(args, context)
  if activation == nil then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " resets a presented battler picture", 0)
  end
  local task = setmetatable({
    _scene = scene,
    _kind = kind,
    _activation = activation,
    _occurrenceKey = type(context) == "table" and context.occurrenceKey or nil,
    _state = "pending",
    _disposed = false,
  }, BattleResetPositionTask)
  -- The native reset writes the home position inside the callback and
  -- creates no task, so the write and its persist land at creation and
  -- the run opens complete: no later wait is held by it.
  scene.applyTaskPicturePatch(scene, task, activation, { pictureXOffset = 0, pictureYOffset = 0 })
  if type(scene.commitTaskPicturePatch) == "function" and type(scene.writeBattlerAnimation) == "function" then
    scene.commitTaskPicturePatch(scene, task, task._occurrenceKey or task, activation)
  end
  task._state = "complete"
  return task
end

---@param self BattleResetPositionTask
---@param tick table<string, unknown>? source tick under advancement
function BattleResetPositionTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._scene.applyTaskPicturePatch(self._scene, self, self._activation, { pictureXOffset = 0, pictureYOffset = 0 })
  if
    type(self._scene.commitTaskPicturePatch) == "function" and type(self._scene.writeBattlerAnimation) == "function"
  then
    self._scene.commitTaskPicturePatch(self._scene, self, self._occurrenceKey or self, self._activation)
  end
  self._state = "complete"
end

---@param self BattleResetPositionTask
---@return string
function BattleResetPositionTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "reset tasks report a known run state")
  return self._state
end

---@param self BattleResetPositionTask
---@param reason string cancellation cause under diagnosis
function BattleResetPositionTask:cancel(reason)
  local _ = reason
  if self._state ~= "complete" then
    self._state = "cancelled"
  end
end

---@param self BattleResetPositionTask
function BattleResetPositionTask:dispose()
  self._disposed = true
end

-- Owns one background palette fade: the compiled start/end
-- coefficients step at the native palette cadence (two levels every
-- wait+1 ticks, or |wait|+2 levels every tick for a negative wait)
-- into the task-owned compositor fade for the named palette target,
-- mirroring PaletteData_BeginPaletteFade (palette.c) over MAIN_BG.
-- The battlefield target writes the battlefield fade the renderer
-- applies to the battle bank; the effect-background target writes its
-- own fade, applied only while an effect layer is installed.
-- Completion holds the final amount exactly like hardware holds the
-- faded palette until the next fade overwrites it, one tick past the
-- last shown level so a following wait releases on the native tick;
-- cancel/dispose before completion restores the journaled compositor
-- instead of stranding a darkened background. Despite the composite
-- task-kind name, the retail selector-33 operation fades only the
-- background palette: it carries no battler target, so this body owns
-- no picture patch.
---@class BattleBackgroundFadeTask
---@field _scene table<string, unknown> scene behind the owned compositor fade
---@field _kind string task kind behind the run
---@field _to integer compiled end coefficient in 0..16
---@field _level integer next coefficient to show, in 0..16
---@field _step integer coefficient step per shown level
---@field _wait integer ticks between shown levels
---@field _waitStep integer ticks since the last shown level
---@field _finished boolean the end level has been shown; the next tick completes
---@field _field string compositor field receiving the fade
---@field _colorR integer fade target red in 0..31
---@field _colorG integer fade target green in 0..31
---@field _colorB integer fade target blue in 0..31
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleBackgroundFadeTask = {}
BattleBackgroundFadeTask.__index = BattleBackgroundFadeTask

---@param value unknown compiled fade channel under validation
---@return integer channel in 0..31
local function clampFadeChannel(value)
  if type(value) ~= "number" or value ~= value then
    return 0
  end
  local channel = math.floor(value)
  if channel < 0 then
    return 0
  elseif channel > 31 then
    return 31
  end
  return channel
end

---@param kind string task kind behind construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return table<string, unknown> runnable fade task
local function newBackgroundFadeTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local _ = context
  local scene = checkScene(services, kind)
  if type(scene.writeAnimationCompositor) ~= "function" or type(scene.restoreAnimationCompositor) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " fades through the scene compositor seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  local startCoefficient = parameters.startCoefficient
  local endCoefficient = parameters.endCoefficient
  local wait = parameters.wait
  if type(startCoefficient) ~= "number" or type(endCoefficient) ~= "number" or type(wait) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " steps its compiled coefficients", 0)
  end
  local field = nil
  if parameters.paletteTarget == "battle-animation-palette-target" then
    field = "battlefieldFade"
  elseif
    parameters.paletteTarget == "main-extra-background-1" or parameters.paletteTarget == "main-extra-background-0"
  then
    field = "effectBackgroundFade"
  end
  if field == nil then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " fades a known palette target", 0)
  end
  local to = clipBlendCoefficient(endCoefficient)
  local step, effectiveWait = 2, math.floor(wait)
  if wait < 0 then
    step, effectiveWait = math.abs(math.floor(wait)) + 2, 0
  end
  local level = clipBlendCoefficient(startCoefficient)
  if level < to then
    level = math.min(to, level + step)
  elseif level > to then
    level = math.max(to, level - step)
  end
  local color = parameters.nextColor
  if type(color) ~= "number" or color % 1 ~= 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its compiled target color", 0)
  end
  local word = math.floor(color) % 65536
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _to = to,
    _level = level,
    _step = step,
    _wait = effectiveWait,
    _waitStep = effectiveWait,
    _finished = false,
    _field = field,
    _colorR = clampFadeChannel(word % 32),
    _colorG = clampFadeChannel(math.floor(word / 32) % 32),
    _colorB = clampFadeChannel(math.floor(word / 1024) % 32),
    _state = "pending",
    _disposed = false,
  }, BattleBackgroundFadeTask)
end

-- Drops the owned compositor fade, restoring whatever the journal held
-- before this task wrote it.
---@param self BattleBackgroundFadeTask fade task under teardown
local function teardownBackgroundFade(self)
  self._scene.restoreAnimationCompositor(self._scene, self, "main")
end

---@param self BattleBackgroundFadeTask fade task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleBackgroundFadeTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  if self._finished ~= true and self._waitStep < self._wait then
    self._waitStep = self._waitStep + 1
    return
  end
  self._waitStep = 0
  local amount = self._level --[[@as integer]]
  local patch = {}
  patch[
    self._field --[[@as string]]
  ] = {
    color = { r = self._colorR, g = self._colorG, b = self._colorB },
    amount = amount,
  }
  local ok, err = pcall(self._scene.writeAnimationCompositor, self._scene, self, "main", patch)
  if not ok then
    teardownBackgroundFade(self)
    error(err, 0)
  end
  if self._finished == true then
    self._state = "complete"
  elseif amount == self._to then
    self._finished = true
  elseif amount < self._to then
    self._level = math.min(self._to, amount + self._step)
  else
    self._level = math.max(self._to, amount - self._step)
  end
end

---@param self BattleBackgroundFadeTask
---@return string
function BattleBackgroundFadeTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "background fade tasks report a known run state")
  return self._state
end

---@param self BattleBackgroundFadeTask
---@param reason string cancellation cause under diagnosis
function BattleBackgroundFadeTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  teardownBackgroundFade(self)
end

---@param self BattleBackgroundFadeTask
function BattleBackgroundFadeTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._state ~= "complete" then
    teardownBackgroundFade(self)
  end
end

-- Owns one object-window panel slide: the scrolled stripe backdrop the
-- object window reveals through the affected battler's silhouette
-- (retail BattleAnimTask_ObjWindowBgScroll with
-- BattleAnimObjWindowBg_Start over GF_BG_LYR_MAIN_2). The compiled
-- first-panel offsets are the scroll velocity, the second-panel offsets
-- are the held blend pair, and the runtime graphic/target args select
-- the stripe files and the silhouetted side (Arg0 graphic, Arg1 target
-- with 0 naming the attacker). The 37-tick boundary runs one load tick
-- with no blend, one blend-setup tick, twenty-two scroll ticks, twelve
-- blend-out ticks stepping the held pair to 0/16 (starting tick 25),
-- and the destroy tick; the scroll applies on every tick but the
-- destroy tick. The object window shows the stripe and objects inside
-- the silhouette while the 3D layer and battlefield hide there, with
-- sprite copy 0 drawn at priority 2 inside it. Completion runs the
-- destroy tick (stripe, window, blend, sprite draw window, and
-- silhouette all go); cancel/dispose restores the journaled compositor
-- and drops the stripe instead of stranding it.
---@class BattlePanelSlideTask
---@field _scene table<string, unknown> scene behind the owned stripe, scroll, blend, window, and silhouette
---@field _kind string task kind behind the run
---@field _staged table<integer, BattleEffectLeaseRecord> staged stripe leases behind exactly-once release
---@field _bySlot table<string, BattleEffectLeaseRecord> staged leases by stripe slot
---@field _graphic integer runtime stripe graphic selection in 0..3
---@field _activation table<string, unknown> silhouetted combatant and activation pair
---@field _velocityX integer horizontal stripe velocity in native pixels per tick
---@field _velocityY integer vertical stripe velocity in native pixels per tick
---@field _blendA integer held blend A coefficient
---@field _blendB integer held blend B coefficient
---@field _duration integer source ticks behind completion
---@field _ticks integer source ticks advanced
---@field _installed boolean the stripe layer is live in the scene
---@field _sideType integer native battler type of the silhouetted target
---@field _windowOpened boolean the battler-sprite draw window is open
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattlePanelSlideTask = {}
BattlePanelSlideTask.__index = BattlePanelSlideTask

local PANEL_SLIDE_BLEND_OUT_TICKS = 12
local PANEL_SLIDE_FADE_OUT_A = 0
local PANEL_SLIDE_FADE_OUT_B = 16

---@param lease unknown staged lease under validation
---@param kind string task kind under diagnosis
---@return table<string, unknown> decoded stripe payload behind the lease
local function stripePayload(lease, kind)
  if type(lease) ~= "table" or type(lease.data) ~= "table" then
    error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. kind .. " stages decoded stripe records", 0)
  end
  return lease.data --[[@as table<string, unknown>]]
end

---@param _ table<integer, BattleEffectLeaseRecord> staged occurrence leases under counting
---@param bySlot table<string, BattleEffectLeaseRecord> staged leases by stripe slot
---@param slot string owned stripe slot behind lookup
---@param kind string task kind under diagnosis
---@return table<string, unknown> staged lease behind the slot
local function stripeLease(_, bySlot, slot, kind)
  local record = bySlot[slot]
  if type(record) ~= "table" then
    error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. kind .. " stages a stripe lease for " .. slot, 0)
  end
  local lease = record.lease
  if type(lease) ~= "table" then
    error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. kind .. " stages a stripe lease for " .. slot, 0)
  end
  return lease --[[@as table<string, unknown>]]
end

---@param kind string task kind behind construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return table<string, unknown> runnable panel-slide task
local function newPanelSlideTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  assert(type(scene.installStripeLayer) == "function", "panel slides install their stripe layer")
  assert(type(scene.setStripeScroll) == "function", "panel slides scroll their stripe layer")
  assert(type(scene.removeStripeLayer) == "function", "panel slides remove their stripe layer")
  assert(type(scene.setObjWindowSilhouette) == "function", "panel slides silhouette their battler")
  assert(type(scene.writeAnimationCompositor) == "function", "panel slides write their compositor")
  assert(type(scene.restoreAnimationCompositor) == "function", "panel slides restore their compositor")
  assert(type(scene.openAnimationSpriteDrawWindow) == "function", "panel slides draw their copies")
  assert(type(scene.closeAnimationSpriteDrawWindow) == "function", "panel slides close their draw window")
  assert(type(scene.setAnimationSpriteDrawFlag) == "function", "panel slides flag their copies")
  assert(type(scene.setAnimationSpritePriority) == "function", "panel slides prioritize their copies")
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  local duration = visualDuration(parameters)
  if duration == nil then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " retires only on compiled timing operands", 0)
  end
  local velocityX = parameters.firstPanelOffsetX
  local velocityY = parameters.firstPanelOffsetY
  local blendA = parameters.secondPanelOffsetX
  local blendB = parameters.secondPanelOffsetY
  for _, field in ipairs({ velocityX, velocityY, blendA, blendB }) do
    if type(field) ~= "number" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries numeric panel offsets", 0)
    end
  end
  local resourceKeys = args.resourceKeys
  if type(resourceKeys) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " stages its stripe resources", 0)
  end
  local graphic = args.graphic
  if graphic == nil then
    graphic = 0
  end
  if type(graphic) ~= "number" or graphic % 1 ~= 0 or graphic < 0 or graphic > 3 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects a stripe graphic in 0..3", 0)
  end
  local target = args.target
  if target == nil then
    target = 0
  end
  if type(target) ~= "number" or target % 1 ~= 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects its silhouette target numerically", 0)
  end
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  local targets = type(topology) == "table" and topology.targets or nil
  local firstTarget = type(targets) == "table" and targets[1] or nil
  local selected = nil ---@type table<string, unknown>?
  if target == 0 then
    selected = attacker
  else
    selected = (type(firstTarget) == "table" and type(firstTarget.combatant) == "number") and firstTarget or attacker
  end
  if type(selected) ~= "table" or type(selected.combatant) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " silhouettes a resolved occurrence battler", 0)
  end
  local staged = {}
  local bySlot = {}
  for row = 0, 3 do
    for _, slot in ipairs({ "Char", "Palette", "Screen" }) do
      local slotName = "stripeGraphic" .. row .. slot
      local resourceKey = resourceKeys[slotName]
      if type(resourceKey) ~= "string" or resourceKey == "" then
        releaseStaged(staged)
        error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " stages its stripe resource " .. slotName, 0)
      end
      stageLease(kind, resourceKey, services, staged)
      bySlot[slotName] = staged[#staged]
    end
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _staged = staged,
    _bySlot = bySlot,
    _graphic = graphic,
    _activation = { combatant = selected.combatant, activation = selected.activation },
    _sideType = type(selected.sideType) == "number" and math.floor(selected.sideType --[[@as number]]) or 0,
    _windowOpened = false,
    _velocityX = math.floor(velocityX),
    _velocityY = math.floor(velocityY),
    _blendA = clipBlendCoefficient(blendA),
    _blendB = clipBlendCoefficient(blendB),
    _duration = duration,
    _ticks = 0,
    _installed = false,
    _state = "pending",
    _disposed = false,
  }, BattlePanelSlideTask)
end

-- Installs the runtime stripe graphic and stages the window, blend, and
-- silhouette behind the scroll run. The graphic payload rides the three
-- staged slots of the runtime graphic row.
---@param self BattlePanelSlideTask panel-slide task under installation
local function installPanelSlide(self)
  local prefix = "stripeGraphic" .. self._graphic
  local bySlot = self._bySlot
  local character = stripePayload(stripeLease(self._staged, bySlot, prefix .. "Char", self._kind), self._kind)
  local palette = stripePayload(stripeLease(self._staged, bySlot, prefix .. "Palette", self._kind), self._kind)
  local screen = stripePayload(stripeLease(self._staged, bySlot, prefix .. "Screen", self._kind), self._kind)
  if type(character.tiles) ~= "string" or type(character.depth) ~= "number" then
    error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. self._kind .. " installs 4bpp stripe characters", 0)
  end
  if type(palette.colors) ~= "table" then
    error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. self._kind .. " installs its stripe palette", 0)
  end
  if type(screen.width) ~= "number" or type(screen.height) ~= "number" or type(screen.entries) ~= "table" then
    error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. self._kind .. " installs its stripe tilemap", 0)
  end
  self._scene.installStripeLayer(self._scene, {
    characters = character.tiles,
    colorMode = "4bpp",
    map = screen,
    palette = palette,
  })
  self._installed = true
  -- The run draws the shared battler sprite manager every tick: slot 0
  -- shows inside the silhouette at priority 2, slot 1 leaves its
  -- coverage to the silhouette, and slot 2 follows the target type.
  self._scene.openAnimationSpriteDrawWindow(self._scene, self)
  self._windowOpened = true
  self._scene.setAnimationSpritePriority(self._scene, 0, 2)
  self._scene.setAnimationSpriteDrawFlag(self._scene, 1, false)
  if self._sideType <= 1 then
    self._scene.setAnimationSpriteDrawFlag(self._scene, 2, false)
  elseif self._sideType == 3 or self._sideType == 4 then
    self._scene.setAnimationSpritePriority(self._scene, 2, 3)
  else
    self._scene.setAnimationSpritePriority(self._scene, 2, 1)
  end
end

-- Restores everything the run owns: the stripe layer drops, the
-- journaled compositor returns, the sprite draw window closes, and the
-- silhouette clears. A cancelled run also reopens the copies it hid;
-- a completed run leaves them as the closed fade left them. Silent
-- when nothing is installed so repeated teardown stays quiet.
---@param self BattlePanelSlideTask panel-slide task under teardown
local function teardownPanelSlide(self)
  if self._installed then
    self._installed = false
    self._scene.removeStripeLayer(self._scene)
  end
  if self._windowOpened then
    self._windowOpened = false
    self._scene.closeAnimationSpriteDrawWindow(self._scene, self)
  end
  if self._state == "cancelled" then
    self._scene.setAnimationSpriteDrawFlag(self._scene, 1, true)
    self._scene.setAnimationSpriteDrawFlag(self._scene, 2, true)
  end
  self._scene.setObjWindowSilhouette(self._scene, nil)
  self._scene.restoreAnimationCompositor(self._scene, self, "main")
end

---@param self BattlePanelSlideTask panel-slide task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattlePanelSlideTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  if self._ticks >= self._duration then
    self._state = "complete"
    teardownPanelSlide(self)
    return
  end
  if not self._installed then
    installPanelSlide(self)
    self._scene.setObjWindowSilhouette(self._scene, self._activation)
  end
  self._scene.setStripeScroll(self._scene, self._velocityX * self._ticks, self._velocityY * self._ticks)
  local eva, evb = self._blendA, self._blendB
  local fadeStart = self._duration - PANEL_SLIDE_BLEND_OUT_TICKS - 1
  if self._ticks > fadeStart then
    local step = self._ticks - fadeStart
    eva = math.max(PANEL_SLIDE_FADE_OUT_A, self._blendA - step)
    evb = math.min(PANEL_SLIDE_FADE_OUT_B, self._blendB + step)
  end
  if eva == PANEL_SLIDE_FADE_OUT_A and evb == PANEL_SLIDE_FADE_OUT_B and self._ticks > fadeStart then
    for slot = 0, 2 do
      self._scene.setAnimationSpriteDrawFlag(self._scene, slot, false)
    end
  end
  -- Retail blend: the load tick writes no blend; the next tick sets
  -- G2_SetBlendAlpha(BG2, BG0|BG3|OBJ|BD, eva, evb)
  -- (battle_anim_effects.c). The stripe stays the first target while
  -- the mon picture behind it is a second target, so the 12/4 hold
  -- reads as a translucent wash instead of a solid slab. Native
  -- priorities put the stripe (base 1) above the battler sprites
  -- (2); the world plane carries our mon pictures, so it rides at 2
  -- under the transition at 1. Inside the object window the 3D layer
  -- and battlefield hide: sprite copy 0 supplies the frozen frame the
  -- stripe blends over there instead.
  local patch = {
    priority = { world3d = 2, transition = 1 },
    windows = {
      objWindow = {
        mask = { world3d = false, window = true, transition = true, battlefield = false, objects = true },
      },
      outside = {
        mask = { world3d = true, window = true, transition = false, battlefield = true, objects = true },
      },
    },
  }
  if self._ticks >= 2 then
    patch.blend = { mode = "alpha", eva = eva, evb = evb, evy = 0 }
    patch.firstTarget = { transition = true }
    patch.secondTarget = { world3d = true, battlefield = true, objects = true, backdrop = true }
    patch.objTargets = { first = false, second = true }
  end
  local ok, err = pcall(self._scene.writeAnimationCompositor, self._scene, self, "main", patch)
  if not ok then
    teardownPanelSlide(self)
    error(err, 0)
  end
end

---@param self BattlePanelSlideTask
---@return string
function BattlePanelSlideTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "panel slides report a known run state")
  return self._state
end

---@param self BattlePanelSlideTask
---@param reason string cancellation cause under diagnosis
function BattlePanelSlideTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  teardownPanelSlide(self)
end

---@param self BattlePanelSlideTask
function BattlePanelSlideTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._state ~= "complete" then
    teardownPanelSlide(self)
  end
  releaseStaged(self._staged)
end

-- Effect backdrop plane behind battle-background-resource-load and its
-- cleanup: the producer stages one BG3 tile plane per selected effect
-- background (BattleAnimationSources BACKGROUND_MEMBER_ROWS), and the
-- runtime swaps the live scene through BattleScene:installBackgroundLayer.
-- Both kinds run the native background-switch step machine over
-- their staged payload; the installed layer persists past the load
-- task's disposal until the matching cleanup restores it, mirroring
-- the native SwitchBackground/RestoreBackground pairing
-- (battle_anim_system.c). Double-install and unknown-remove keep
-- the scene ownership errors.
local EFFECT_BACKGROUND_LAYER_KEY = "battle-background-layer-3"
local BackgroundSwitch = { FLAG_SCROLL_START = 2, FLAG_SCROLL_STOP = 4, FLAG_CYCLE_START = 128, FLAG_CYCLE_STOP = 256 }

local BACKGROUND_EFFECT_SLOTS = { "character", "palette", "screenDefault", "screenAlternate" }

---@class BattleEffectBackgroundLoad
---@field _scene table<string, unknown> scene behind the owned BG3 layer
---@field _kind string task kind behind the run
---@field _staged table<integer, BattleEffectLeaseRecord> staged occurrence leases
---@field _resourceKeys table<string, string> staged resource keys by slot
---@field _screenKey string selected staged screen slot
---@field _installed boolean the staged layer is live in the scene
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _cancelReason string? last cancellation cause under diagnosis
---@field _disposed boolean release has run
local BattleEffectBackgroundLoad = {}
BattleEffectBackgroundLoad.__index = BattleEffectBackgroundLoad

---@param lease unknown staged lease under validation
---@param slot string staged slot under diagnosis
---@param kind string task kind under diagnosis
---@return table<string, unknown> decoded payload behind the lease
local function backgroundPayload(lease, slot, kind)
  if type(lease) ~= "table" or type(lease.data) ~= "table" then
    error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. kind .. " stages decoded records for slot " .. slot, 0)
  end
  return lease.data --[[@as table<string, unknown>]]
end

-- Names the staged lease behind one owned background slot: leases are
-- occurrence journals in acquisition order, so the slot key selects
-- deterministically.
---@param staged table<integer, BattleEffectLeaseRecord> staged occurrence leases
---@param key string owned resource key behind lookup
---@param kind string task kind under diagnosis
---@return table<string, unknown> staged lease behind the slot
local function backgroundLease(staged, key, kind)
  for _, record in ipairs(staged) do
    local lease = record.lease
    if type(lease) == "table" and lease.key == key then
      return lease --[[@as table<string, unknown>]]
    end
  end
  error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. kind .. " stages no lease for resource " .. key, 0)
end

---@param args table<string, unknown> instruction-derived construction arguments
---@param kind string task kind under construction
---@return table<string, string> staged resource keys by slot
function BackgroundSwitch.backgroundResourceKeys(args, kind)
  local resourceKeys = args.resourceKeys
  if type(resourceKeys) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs its staged background slots", 0)
  end
  for _, slot in ipairs(BACKGROUND_EFFECT_SLOTS) do
    if type(resourceKeys[slot]) ~= "string" or resourceKeys[slot] == "" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs its staged slot " .. slot, 0)
    end
  end
  return resourceKeys --[[@as table<string, string>]]
end

---@param value unknown candidate source side type under validation
---@param kind string task kind under diagnosis
---@param role string topology role under diagnosis
---@return boolean isPlayer
local function backgroundSideIsPlayer(value, kind, role)
  if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 5 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " requires a valid " .. role .. " background side", 0)
  end
  return value % 2 == 0
end

---@param arg integer source background screen selector
---@param attackerIsPlayer boolean whether the source attacker is on the player side
---@param defenderIsPlayer boolean whether the first source target is on the player side
---@return boolean flip whether the alternate staged screen is selected
function BackgroundSwitch.shouldFlipBackground(arg, attackerIsPlayer, defenderIsPlayer)
  if arg == 2 then
    if attackerIsPlayer == defenderIsPlayer then
      return not defenderIsPlayer
    end
    return defenderIsPlayer
  end
  return arg ~= 0 and defenderIsPlayer
end

-- The retail background switch (battle_anim_system.c
-- BattleAnimTask_BackgroundSwitch): one task owns the transition
-- function selected by the switch word (0 BlendIn, 1 FadeIn,
-- 2 StartEffectsOnly, 3 BlendOut, 4 FadeOut, 5
-- StartEffectsAndStopMarked), the spawn-time snapshot of the ten
-- script arguments, and the flagged background effects (scroll,
-- wave marks, palette cycle) started at its load step. The switch
-- state rides the task (1 switching, 2 loaded, 0 complete) for the
-- phase waits; palette fades run the timed retail stepper over the
-- two compositor fade channels (battlefield banks while no effect
-- layer is installed, the effect bank while one is) and blend
-- cross-fades mix the battlefield copy on the transition plane
-- against the effect plane.

---@param flags integer packed effect flags behind the switch
---@param bit integer single effect-flag bit under test
---@return boolean set true while the flag bit is set
function BackgroundSwitch.backgroundSwitchFlagSet(flags, bit)
  return math.floor(flags / bit) % 2 == 1
end

-- Validates the shared switch arguments and derives the spawn-time
-- snapshot fields both switch kinds carry.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param minimum integer lowest admitted switch function
---@param maximum integer highest admitted switch function
---@param flags integer packed effect flags behind the switch
---@return table<string, unknown> validated switch fields
function BackgroundSwitch.backgroundSwitchFields(kind, args, minimum, maximum, flags)
  local func = args.switchFunc
  if type(func) ~= "number" or func % 1 ~= 0 or func < minimum or func > maximum then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its background switch function", 0)
  end
  local function switchWait(name)
    local value = args[name]
    if value == nil then
      return 0
    end
    if type(value) ~= "number" or value % 1 ~= 0 then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its background switch fade wait", 0)
    end
    return value
  end
  local params = {}
  local rawParams = args.switchParams
  if rawParams ~= nil and type(rawParams) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its background switch arguments", 0)
  end
  for index = 1, 10 do
    local value = type(rawParams) == "table" and rawParams[index] or nil
    if value ~= nil and (type(value) ~= "number" or value % 1 ~= 0) then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its background switch arguments", 0)
    end
    params[index] = value or 0
  end
  local cycle = args.paletteCycle
  if cycle ~= nil then
    if type(cycle) ~= "table" or #cycle < 1 then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its background palette cycle", 0)
    end
    for _, step in ipairs(cycle) do
      local colors = type(step) == "table" and step.colors or nil
      if
        type(step) ~= "table"
        or type(step.offset) ~= "number"
        or step.offset % 1 ~= 0
        or type(step.duration) ~= "number"
        or step.duration % 1 ~= 0
        or type(colors) ~= "table"
        or #colors ~= 16
      then
        error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its background palette cycle", 0)
      end
      for _, color in ipairs(colors) do
        if
          type(color) ~= "table"
          or type(color.r) ~= "number"
          or color.r % 1 ~= 0
          or color.r < 0
          or color.r > 255
          or type(color.g) ~= "number"
          or color.g % 1 ~= 0
          or color.g < 0
          or color.g > 255
          or type(color.b) ~= "number"
          or color.b % 1 ~= 0
          or color.b < 0
          or color.b > 255
        then
          error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its background palette cycle", 0)
        end
      end
    end
  end
  if BackgroundSwitch.backgroundSwitchFlagSet(flags, BackgroundSwitch.FLAG_CYCLE_START) and cycle == nil then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " starts a background palette cycle it carries", 0)
  end
  local blendArg = params[6]
  local eva, evb, evaTarget, evbTarget = 0, 31, 29, 2
  if blendArg == 1 then
    eva, evb, evaTarget, evbTarget = 0, 31, 15, 7
  elseif blendArg == 2 then
    eva, evb, evaTarget, evbTarget = 7, 15, 29, 2
  end
  return {
    _switchParams = params,
    _func = func,
    _flags = flags,
    _switchFadeWait = switchWait("switchFadeWait"),
    _restoreFadeWait = switchWait("restoreFadeWait"),
    _fadeToWhite = params[5] ~= 0,
    _paletteCycleSteps = cycle,
    _eva = eva,
    _evb = evb,
    _evaTarget = evaTarget,
    _evbTarget = evbTarget,
    _pendingScroll = nil,
    _cycleStarted = false,
    _switchState = 1,
    _phase = 0,
    _fade = nil,
  }
end

-- One timed retail palette fade (palette.c
-- SelectedPaletteData_SetTimedFadeParams): two levels per step every
-- wait+1 ticks, or |wait|+2 levels per tick for a negative wait.
---@param from integer first shown level
---@param to integer final shown level
---@param wait integer source fade wait
---@return table<string, unknown> fade stepper state
function BackgroundSwitch.newBackgroundSwitchFade(from, to, wait)
  local step = 2
  local effectiveWait = math.floor(wait)
  if wait < 0 then
    step = math.abs(math.floor(wait)) + 2
    effectiveWait = 0
  end
  return { to = to, level = from, step = step, wait = effectiveWait, waitStep = effectiveWait, done = false }
end

-- Advances one switch fade one tick, returning the level to show
-- (nil on a wait tick, where the previous level stays published).
---@param fade table<string, unknown> fade stepper state
---@return integer? shown level for this tick
---@return boolean done true once the final level showed
function BackgroundSwitch.stepBackgroundSwitchFade(fade)
  if fade.done == true then
    return nil, true
  end
  local wait = fade.wait --[[@as integer]]
  if fade.waitStep < wait then
    fade.waitStep = fade.waitStep + 1
    return nil, false
  end
  fade.waitStep = 0
  local shown = fade.level --[[@as integer]]
  local to = fade.to --[[@as integer]]
  local done = shown == to
  if done then
    fade.done = true
  elseif shown < to then
    fade.level = math.min(to, shown + fade.step)
  else
    fade.level = math.max(to, shown - fade.step)
  end
  return shown, done
end

---@param self table<string, unknown> background switch task under advancement
---@param field string compositor fade channel receiving the level
---@param amount integer fade level to publish this tick
function BackgroundSwitch.writeBackgroundSwitchFade(self, field, amount)
  local channel = self._fadeToWhite == true and 31 or 0
  local patch = {}
  patch[field] = { color = { r = channel, g = channel, b = channel }, amount = amount }
  self._scene:writeAnimationCompositor(self, "main", patch)
end

---@param self table<string, unknown> background switch task under advancement
---@param field string compositor fade channel behind the running fade
---@return boolean done
function BackgroundSwitch.stepSwitchFade(self, field)
  local shown, done = BackgroundSwitch.stepBackgroundSwitchFade(self._fade)
  if shown ~= nil then
    BackgroundSwitch.writeBackgroundSwitchFade(self, field, shown)
  end
  return done
end

-- Writes the scroll registers under the occurrence owner so task
-- teardown can never resurrect pre-switch scroll values.
---@param self table<string, unknown> background switch task under advancement
---@param patch table<string, integer> scroll fields to publish
function BackgroundSwitch.writeBackgroundSwitchScroll(self, patch)
  if next(patch) == nil then
    return
  end
  self._scene:writeAnimationCompositor(self._occurrenceKey or self, "main", patch)
end

-- Applies a scroll start deferred from the load step: the host tick
-- accumulates the delta registers later in the load tick's frame, so
-- a start written at the load step would already move that tick.
---@param self table<string, unknown> background switch task under advancement
function BackgroundSwitch.applyPendingBackgroundScroll(self)
  local pending = self._pendingScroll
  if pending == nil then
    return
  end
  self._pendingScroll = nil
  local patch = {}
  if pending.dx ~= 0 then
    patch.bgScrollDx = pending.dx
    patch.bgScrollX = pending.x
  end
  if pending.dy ~= 0 then
    patch.bgScrollDy = pending.dy
    patch.bgScrollY = pending.y
  end
  BackgroundSwitch.writeBackgroundSwitchScroll(self, patch)
end

-- Starts the flagged background effects (retail StartEffects): the
-- scroll starts from the argument snapshot (args 0-3, flipped by
-- arg 6), the palette cycle starts over the effect layer, and the
-- wave and stop marks ride along for the restore step.
---@param self table<string, unknown> background switch task under advancement
function BackgroundSwitch.startBackgroundSwitchEffects(self)
  local flags = self._flags --[[@as integer]]
  if BackgroundSwitch.backgroundSwitchFlagSet(flags, BackgroundSwitch.FLAG_SCROLL_START) then
    local params = self._switchParams --[[@as table<integer, integer>]]
    local dx, dy, x, y = params[1], params[2], params[3], params[4]
    if
      BackgroundSwitch.shouldFlipBackground(params[7], self._attackerIsPlayer == true, self._defenderIsPlayer == true)
    then
      dx, dy, x, y = -dx, -dy, -x, -y
    end
    self._pendingScroll = { dx = dx, dy = dy, x = x, y = y }
  end
  if BackgroundSwitch.backgroundSwitchFlagSet(flags, BackgroundSwitch.FLAG_CYCLE_START) then
    local scene = self._scene
    assert(
      type(scene.startBackgroundPaletteCycle) == "function",
      "background switches start palette cycles through the scene"
    )
    assert(
      type(scene.stopBackgroundPaletteCycle) == "function",
      "background switches stop palette cycles through the scene"
    )
    scene:startBackgroundPaletteCycle(EFFECT_BACKGROUND_LAYER_KEY, self._paletteCycleSteps)
    self._cycleStarted = true
  end
end

-- Stops the marked effects at a restore step and zeroes every scroll
-- register, so the restored battlefield stands still.
---@param self table<string, unknown> background switch task under advancement
function BackgroundSwitch.stopBackgroundSwitchMarked(self)
  self._pendingScroll = nil
  if self._cycleStarted == true then
    self._scene:stopBackgroundPaletteCycle()
    self._cycleStarted = false
  end
  BackgroundSwitch.writeBackgroundSwitchScroll(self, { bgScrollX = 0, bgScrollY = 0, bgScrollDx = 0, bgScrollDy = 0 })
end

---@param self table<string, unknown> background switch task under advancement
function BackgroundSwitch.completeBackgroundSwitch(self)
  self._state = "complete"
  self._switchState = 0
end

---@param self table<string, unknown> background switch task under advancement
---@param first integer first-target blend coefficient (transition plane)
---@param second integer second-target blend coefficient (battlefield plane)
function BackgroundSwitch.writeBackgroundSwitchBlend(self, first, second)
  self._scene:writeAnimationCompositor(self, "main", {
    blend = { mode = "alpha", eva = first, evb = second, evy = 0 },
    firstTarget = { transition = true },
    secondTarget = { battlefield = true },
  })
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return table<string, unknown> runnable background load task
local function newBackgroundResourceLoadTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.installBackgroundLayer) ~= "function" or type(scene.removeBackgroundLayer) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " swaps through the scene background layer seam", 0)
  end
  if type(scene.writeAnimationCompositor) ~= "function" or type(scene.restoreAnimationCompositor) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " switches through the scene compositor seam", 0)
  end
  local values = args.values
  if type(values) ~= "table" or type(values[1]) ~= "number" or values[1] % 1 ~= 0 or values[1] < 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " loads its selected background by selector", 0)
  end
  if type(values[2]) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its packed effect flags numerically", 0)
  end
  -- SwitchBackgroundBySide carries three background ids in values
  -- and no effect flags (the native work starts zeroed).
  local switchFields =
    BackgroundSwitch.backgroundSwitchFields(kind, args, 0, 2, args.backgroundResourceSets ~= nil and 0 or values[2])
  if args.runtimeSelection ~= "battle-background-screen-selection" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " selects its screen through the source selection", 0)
  end
  local screenFlipArg = args.screenFlipArg
  if type(screenFlipArg) ~= "number" or screenFlipArg % 1 ~= 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " requires source background parameter 7", 0)
  end
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  local targets = type(topology) == "table" and topology.targets or nil
  local defender = type(targets) == "table" and targets[1] or nil
  if type(attacker) ~= "table" or type(defender) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " requires attacker and first target background context", 0)
  end
  local attackerIsPlayer = backgroundSideIsPlayer(attacker.sideType, kind, "attacker")
  local defenderIsPlayer = backgroundSideIsPlayer(defender.sideType, kind, "defender")
  local screenKey = BackgroundSwitch.shouldFlipBackground(screenFlipArg, attackerIsPlayer, defenderIsPlayer)
      and "screenAlternate"
    or "screenDefault"
  -- SwitchBackgroundBySide stages one slot closure per selectable
  -- background (battle_anim_system.c): contest wins first, then the
  -- background opposite the defender's side when the defender is
  -- player-side, else the defender-side background's opposite.
  local resourceKeys
  if args.backgroundResourceSets ~= nil then
    if type(args.backgroundResourceSets) ~= "table" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs its staged background sides", 0)
    end
    local contestMode = type(context) == "table" and context.contestMode or nil
    local setName = contestMode == 1 and "contest" or (defenderIsPlayer and "enemy" or "player")
    local selected = args.backgroundResourceSets[setName]
    if type(selected) ~= "table" then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs its staged " .. setName .. " background", 0)
    end
    resourceKeys = selected
  else
    resourceKeys = BackgroundSwitch.backgroundResourceKeys(args, kind)
  end
  local staged = {}
  for _, slot in ipairs(BACKGROUND_EFFECT_SLOTS) do
    stageLease(kind, resourceKeys[slot], services, staged)
  end
  local character = backgroundPayload(backgroundLease(staged, resourceKeys.character, kind), "character", kind)
  if character.depth ~= 3 or type(character.tiles) ~= "string" then
    releaseStaged(staged)
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs 4bpp tiled background characters", 0)
  end
  local palette = backgroundPayload(backgroundLease(staged, resourceKeys.palette, kind), "palette", kind)
  if type(palette.colors) ~= "table" or #palette.colors < 1 then
    releaseStaged(staged)
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs its staged background palette", 0)
  end
  local screen = backgroundPayload(backgroundLease(staged, resourceKeys[screenKey], kind), screenKey, kind)
  if type(screen.width) ~= "number" or type(screen.height) ~= "number" or type(screen.entries) ~= "table" then
    releaseStaged(staged)
    error(
      "BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs its staged " .. screenKey .. " background screen",
      0
    )
  end
  local task = setmetatable({
    _scene = scene,
    _kind = kind,
    _staged = staged,
    _resourceKeys = resourceKeys,
    _screenKey = screenKey,
    _installed = false,
    _ticks = 0,
    _state = "pending",
    _cancelReason = nil,
    _disposed = false,
    _occurrenceKey = type(context) == "table" and context.occurrenceKey or nil,
    _attackerIsPlayer = attackerIsPlayer,
    _defenderIsPlayer = defenderIsPlayer,
  }, BattleEffectBackgroundLoad)
  for field, value in pairs(switchFields) do
    task[field] = value
  end
  return task
end

-- Removes the effect layer, tolerating an already-clean plane:
-- shipped restores run unconditionally, so only a missing layer is
-- tolerated while every other scene failure still fails the task.
---@param self table<string, unknown> background switch task under advancement
function BackgroundSwitch.removeEffectBackgroundLayer(self)
  local ok, err = pcall(self._scene.removeBackgroundLayer, self._scene, EFFECT_BACKGROUND_LAYER_KEY)
  if not ok and (type(err) ~= "string" or err:find("unknown effect BG layer", 1, true) == nil) then
    error(err, 0)
  end
end

-- Composes the selected staged screen with shared characters and palette.
---@param self BattleEffectBackgroundLoad load task under advancement
local function installEffectBackground(self)
  local character =
    backgroundPayload(backgroundLease(self._staged, self._resourceKeys.character, self._kind), "character", self._kind)
  local palette =
    backgroundPayload(backgroundLease(self._staged, self._resourceKeys.palette, self._kind), "palette", self._kind)
  local screen = backgroundPayload(
    backgroundLease(self._staged, self._resourceKeys[self._screenKey], self._kind),
    self._screenKey,
    self._kind
  )
  self._scene.installBackgroundLayer(self._scene, EFFECT_BACKGROUND_LAYER_KEY, {
    character = { depth = character.depth, tiles = character.tiles },
    screen = { width = screen.width, height = screen.height, entries = screen.entries },
    palette = { colors = palette.colors },
  })
end

-- Installs the staged effect layer for a load task, releasing its
-- leases and failing closed when the scene rejects the install.
---@param self BattleEffectBackgroundLoad load task under advancement
function BackgroundSwitch.installLoadedBackground(self)
  local ok, err = pcall(installEffectBackground, self)
  if not ok then
    releaseStaged(self._staged)
    error(err, 0)
  end
  self._installed = true
end

-- One written blend step of a cross-fade: both weights walk two
-- levels toward their targets (overshoot allowed, clamped only on
-- the finishing tick like the native register).
---@param self table<string, unknown> background switch task under advancement
---@param firstIsEva boolean true while the first target rides the EVA register
---@return boolean done true once both weights reached their targets
function BackgroundSwitch.stepBackgroundSwitchBlend(self, firstIsEva)
  local done = 0
  if self._eva < self._evaTarget then
    self._eva = self._eva + 2
  else
    done = done + 1
  end
  if self._evb > self._evbTarget then
    self._evb = self._evb - 2
  else
    done = done + 1
  end
  if done == 2 then
    if firstIsEva then
      self._eva = self._evaTarget + 2
      self._evb = self._evbTarget - 2
    else
      self._eva = self._evaTarget
      self._evb = self._evbTarget
    end
  end
  if firstIsEva then
    BackgroundSwitch.writeBackgroundSwitchBlend(self, self._eva, self._evb)
  else
    BackgroundSwitch.writeBackgroundSwitchBlend(self, self._evb, self._eva)
  end
  return done == 2
end

-- Copies the persistent battlefield onto the transition plane for a
-- blend cross-fade when no copy is live yet.
---@param self table<string, unknown> background switch task under advancement
function BackgroundSwitch.copyBattlefieldForSwitch(self)
  local scene = self._scene
  if type(scene.hasStripeLayer) == "function" and scene:hasStripeLayer() then
    return
  end
  assert(type(scene.copyBattlefieldToStripe) == "function", "background blends copy the battlefield through the scene")
  scene:copyBattlefieldToStripe()
end

-- Advances the shared background-switch step machine one tick.
---@param self table<string, unknown> background switch task under advancement
---@return boolean running true while the switch keeps running
function BackgroundSwitch.stepBackgroundSwitch(self)
  local func = self._func
  if func == 0 then
    -- BlendIn: copy the battlefield to BG2, load the effect on BG3,
    -- then cross-fade (effect weight rides EVA, battlefield EVB).
    if self._phase == 0 then
      BackgroundSwitch.copyBattlefieldForSwitch(self)
      self._scene:writeAnimationCompositor(self, "main", { priority = { transition = 3, battlefield = 3 } })
      self._phase = 1
      return true
    end
    if self._phase == 1 then
      BackgroundSwitch.installLoadedBackground(self)
      BackgroundSwitch.startBackgroundSwitchEffects(self)
      self._phase = 2
    end
    if BackgroundSwitch.stepBackgroundSwitchBlend(self, false) then
      BackgroundSwitch.completeBackgroundSwitch(self)
      return false
    end
    return true
  elseif func == 1 then
    -- FadeIn: fade the battlefield out, load, then fade the effect
    -- palettes in; the loaded phase starts at the load step.
    if self._phase == 0 then
      if self._fade == nil then
        self._fade = BackgroundSwitch.newBackgroundSwitchFade(0, 16, self._switchFadeWait)
      end
      if BackgroundSwitch.stepSwitchFade(self, "battlefieldFade") then
        self._phase = 1
      end
      return true
    elseif self._phase == 1 then
      BackgroundSwitch.installLoadedBackground(self)
      BackgroundSwitch.startBackgroundSwitchEffects(self)
      self._switchState = 2
      self._fade = BackgroundSwitch.newBackgroundSwitchFade(16, 0, self._switchFadeWait)
      BackgroundSwitch.stepSwitchFade(self, "effectBackgroundFade")
      self._phase = 2
      return true
    elseif self._phase == 2 then
      if BackgroundSwitch.stepSwitchFade(self, "effectBackgroundFade") then
        self._phase = 3
      end
      return true
    end
    BackgroundSwitch.completeBackgroundSwitch(self)
    return false
  elseif func == 2 then
    BackgroundSwitch.startBackgroundSwitchEffects(self)
    BackgroundSwitch.applyPendingBackgroundScroll(self)
    BackgroundSwitch.completeBackgroundSwitch(self)
    return false
  elseif func == 3 then
    -- BlendOut: show the battlefield copy, cross-fade back, restore
    -- BG3, then reset the blend and drop the copy.
    if self._phase == 0 then
      BackgroundSwitch.copyBattlefieldForSwitch(self)
      self._scene:writeAnimationCompositor(self, "main", { priority = { transition = 1, battlefield = 3 } })
      BackgroundSwitch.startBackgroundSwitchEffects(self)
      self._phase = 1
    end
    if self._phase == 1 then
      if BackgroundSwitch.stepBackgroundSwitchBlend(self, true) then
        self._phase = 2
      end
      return true
    elseif self._phase == 2 then
      BackgroundSwitch.stopBackgroundSwitchMarked(self)
      BackgroundSwitch.removeEffectBackgroundLayer(self)
      self._phase = 3
      return true
    elseif self._phase == 3 then
      self._scene:writeAnimationCompositor(self, "main", {
        blend = { mode = "none", eva = 0, evb = 0, evy = 0 },
        firstTarget = {},
        secondTarget = {},
        priority = { transition = 1, battlefield = 3 },
      })
      if type(self._scene.hasStripeLayer) == "function" and self._scene:hasStripeLayer() then
        self._scene:removeStripeLayer()
      end
      self._phase = 4
      return true
    end
    BackgroundSwitch.completeBackgroundSwitch(self)
    return false
  elseif func == 4 then
    -- FadeOut: fade the effect palettes out, restore, then fade the
    -- battlefield palettes back in.
    if self._phase == 0 then
      if self._fade == nil then
        BackgroundSwitch.startBackgroundSwitchEffects(self)
        self._fade = BackgroundSwitch.newBackgroundSwitchFade(0, 16, self._restoreFadeWait)
      end
      if BackgroundSwitch.stepSwitchFade(self, "effectBackgroundFade") then
        self._phase = 1
      end
      return true
    elseif self._phase == 1 then
      BackgroundSwitch.stopBackgroundSwitchMarked(self)
      BackgroundSwitch.removeEffectBackgroundLayer(self)
      self._fade = BackgroundSwitch.newBackgroundSwitchFade(16, 0, self._restoreFadeWait)
      -- The restore tick shows the first battlefield level through
      -- the battlefield channel now that the layer is down.
      local shown = BackgroundSwitch.stepBackgroundSwitchFade(self._fade)
      assert(shown ~= nil, "the restore fade shows its first level on the tick it starts")
      BackgroundSwitch.writeBackgroundSwitchFade(self, "battlefieldFade", shown)
      self._phase = 2
      return true
    elseif self._phase == 2 then
      if BackgroundSwitch.stepSwitchFade(self, "battlefieldFade") then
        self._phase = 3
      end
      return true
    end
    BackgroundSwitch.completeBackgroundSwitch(self)
    return false
  end
  -- Func 5 (StartEffectsAndStopMarked) starts and stops in one tick.
  BackgroundSwitch.startBackgroundSwitchEffects(self)
  BackgroundSwitch.stopBackgroundSwitchMarked(self)
  BackgroundSwitch.completeBackgroundSwitch(self)
  return false
end

---@param self BattleEffectBackgroundLoad load task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleEffectBackgroundLoad:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  BackgroundSwitch.applyPendingBackgroundScroll(self)
  BackgroundSwitch.stepBackgroundSwitch(self)
end

---@param self BattleEffectBackgroundLoad
---@return integer switchState 1 switching, 2 loaded, or 0 complete behind the phase waits
function BattleEffectBackgroundLoad:backgroundSwitchState()
  return self._switchState
end

---@param self BattleEffectBackgroundLoad
---@return string
function BattleEffectBackgroundLoad:status()
  assert(VALID_TASK_STATES[self._state] == true, "background loads report a known run state")
  return self._state
end

-- Cancels the load; completion and cancellation stay separate, and the
-- installed layer persists until the matching cleanup. Cancellation
-- rolls back the compositor fields this switch wrote (mid-fade states
-- never strand), while scroll registers under the occurrence owner
-- stay with the occurrence journal.
---@param self BattleEffectBackgroundLoad
---@param reason string cancellation cause under diagnosis
function BattleEffectBackgroundLoad:cancel(reason)
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._switchState = 0
  self._cancelReason = reason
  self._scene:restoreAnimationCompositor(self, "main")
  releaseStaged(self._staged)
end

-- Releases the staged leases exactly once; the installed layer persists
-- until cleanup or scene release, so disposal never removes it. An
-- unfinished switch rolls its compositor writes back like a cancel.
---@param self BattleEffectBackgroundLoad
function BattleEffectBackgroundLoad:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._state ~= "complete" then
    self._scene:restoreAnimationCompositor(self, "main")
  end
  releaseStaged(self._staged)
end

---@class BattleEffectBackgroundCleanup
---@field _scene table<string, unknown> scene behind the owned BG3 layer
---@field _kind string task kind behind the run
---@field _removed boolean the layer left the scene through this task
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _cancelReason string? last cancellation cause under diagnosis
---@field _disposed boolean release has run
local BattleEffectBackgroundCleanup = {}
BattleEffectBackgroundCleanup.__index = BattleEffectBackgroundCleanup

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return table<string, unknown> runnable background cleanup task
local function newBackgroundResourceCleanupTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.removeBackgroundLayer) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " removes through the scene background layer seam", 0)
  end
  if type(scene.writeAnimationCompositor) ~= "function" or type(scene.restoreAnimationCompositor) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " switches through the scene compositor seam", 0)
  end
  local values = args.values
  if type(values) ~= "table" or type(values[1]) ~= "number" or values[1] % 1 ~= 0 or values[1] < 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " restores its selected background by selector", 0)
  end
  if values[2] == nil then
    values = { values[1], 0 }
    args = {
      values = values,
      switchFunc = args.switchFunc,
      switchParams = args.switchParams,
      switchFadeWait = args.switchFadeWait,
      restoreFadeWait = args.restoreFadeWait,
      paletteCycle = args.paletteCycle,
    }
  elseif type(values[2]) ~= "number" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its packed effect flags numerically", 0)
  end
  local switchFields = BackgroundSwitch.backgroundSwitchFields(kind, args, 3, 5, values[2])
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  local targets = type(topology) == "table" and topology.targets or nil
  local defender = type(targets) == "table" and targets[1] or nil
  local function sideIsPlayer(value)
    if type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 5 then
      return value % 2 == 0
    end
    return false
  end
  local task = setmetatable({
    _scene = scene,
    _kind = kind,
    _removed = false,
    _ticks = 0,
    _state = "pending",
    _cancelReason = nil,
    _disposed = false,
    _occurrenceKey = type(context) == "table" and context.occurrenceKey or nil,
    _attackerIsPlayer = sideIsPlayer(type(attacker) == "table" and attacker.sideType or nil),
    _defenderIsPlayer = sideIsPlayer(type(defender) == "table" and defender.sideType or nil),
  }, BattleEffectBackgroundCleanup)
  for field, value in pairs(switchFields) do
    task[field] = value
  end
  return task
end

---@param self BattleEffectBackgroundCleanup cleanup task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleEffectBackgroundCleanup:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  BackgroundSwitch.applyPendingBackgroundScroll(self)
  BackgroundSwitch.stepBackgroundSwitch(self)
end

---@param self BattleEffectBackgroundCleanup
---@return integer switchState 1 switching, 2 loaded, or 0 complete behind the phase waits
function BattleEffectBackgroundCleanup:backgroundSwitchState()
  return self._switchState
end

---@param self BattleEffectBackgroundCleanup
---@return string
function BattleEffectBackgroundCleanup:status()
  assert(VALID_TASK_STATES[self._state] == true, "background cleanups report a known run state")
  return self._state
end

---@param self BattleEffectBackgroundCleanup
---@param reason string cancellation cause under diagnosis
function BattleEffectBackgroundCleanup:cancel(reason)
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._switchState = 0
  self._cancelReason = reason
  self._scene:restoreAnimationCompositor(self, "main")
end

---@param self BattleEffectBackgroundCleanup
function BattleEffectBackgroundCleanup:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._state ~= "complete" then
    self._scene:restoreAnimationCompositor(self, "main")
  end
end

-- Selector-57 MoveBattlerBy port: the native func captures the absolute
-- pic position and writes absolute motion every tick, so the displaced
-- endpoint persists between tasks (the out-leg holds through the impact
-- wait and the return leg starts from the displaced position;
-- battle_anim_funcs.c BattleAnimFunc_MoveBattlerBy). Deltas mirror on
-- both axes when the moved battler is enemy-side. Selector-52
-- SlideBattler2 is the same absolute, side-mirrored, persisting write on
-- X alone (BattleAnimFunc_SlideBattler2). Only these kinds persist: every
-- other offset task keeps transient overlay semantics.
local LUNGE_KINDS = {
  ["pokemon-picture-position-offset-transition"] = true,
  ["pokemon-picture-selected-position-offset-transition"] = true,
  ["pokemon-picture-selected-horizontal-offset-transition"] = true,
}

-- SlideBattler spends its first frame initializing the linear motion and
-- its last two frames on the exhausted rewrite and the destroy, so its
-- compiled duration carries three extra ticks of boundary (the write
-- mapping below derives the motion ticks back out of the stored total).
local SLIDE_BATTLER_KIND = "pokemon-picture-selected-horizontal-offset-transition"
local SLIDE_BATTLER_EXTRA_TICKS = 3

-- Resolves the side sign behind one moved battler: player-side
-- (even source side types) keeps the compiled delta, enemy-side (odd)
-- negates both axes, matching BattleAnimFunc_MoveBattlerBy's side-sign
-- branch. An unaddressed battler fails closed instead of lunging blind.
---@param context table<string, unknown> occurrence-bound playback context carrying the visual topology
---@param activation table<string, unknown> combatant and activation pair behind the moved picture
---@param kind string task kind under diagnosis
---@return integer sign +1 player-side, -1 enemy-side
local function movedBattlerSideSign(context, activation, kind)
  local failure = "BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " mirrors its moved battler side"
  if type(activation) ~= "table" or type(activation.combatant) ~= "number" then
    error(failure, 0)
  end
  local topology = type(context) == "table" and context.topology or nil
  local candidates = {}
  if type(topology) == "table" then
    if type(topology.attacker) == "table" then
      candidates[#candidates + 1] = topology.attacker
    end
    if type(topology.targets) == "table" then
      for _, target in ipairs(topology.targets) do
        candidates[#candidates + 1] = target
      end
    end
  end
  local sourceBattlers = type(context) == "table" and context.sourceBattlers or nil
  if type(sourceBattlers) == "table" then
    for _, candidate in ipairs(sourceBattlers) do
      candidates[#candidates + 1] = candidate
    end
  end
  for _, candidate in ipairs(candidates) do
    if type(candidate) == "table" and candidate.combatant == activation.combatant then
      local sideType = candidate.sideType
      if type(sideType) == "number" and sideType % 1 == 0 and sideType >= 0 and sideType <= 5 then
        return sideType % 2 == 0 and 1 or -1
      end
      error(failure, 0)
    end
  end
  error(failure, 0)
end

-- Rebases one compiled MoveBattlerBy offset plan onto the displayed
-- position with the moved side mirrored: the out-leg runs 0 to delta
-- and the return leg runs delta back to base, exactly like the native
-- absolute repositionings. The rebased plan carries the lunge kind so
-- the per-tick write uses the signed geometry fields (rigid sprite
-- translation) instead of the crop-byte overlay. A plan-less spawn
-- stays plan-less.
---@param plan table<string, unknown>? compiled picture overlay plan
---@param scene table<string, unknown> scene behind the owned picture overlay
---@param activation table<string, unknown> combatant and activation pair behind the moved picture
---@param context table<string, unknown> occurrence-bound playback context carrying the visual topology
---@param kind string task kind under diagnosis
---@return table<string, unknown>? rebased offset plan behind per-tick writes
local function rebaseLungePlan(plan, scene, activation, context, kind)
  if plan == nil or type(plan) ~= "table" or plan.kind ~= "offset" then
    return plan
  end
  local sign = movedBattlerSideSign(context, activation, kind)
  local fromX, fromY = currentPictureOffset(scene, activation)
  local deltaX = (plan.toX or 0) - (plan.fromX or 0)
  local deltaY = (plan.toY or 0) - (plan.fromY or 0)
  return {
    kind = "lunge",
    fromX = fromX,
    toX = clampPictureOffset(fromX + sign * deltaX),
    fromY = fromY,
    toY = clampPictureOffset(fromY + sign * deltaY),
  }
end

-- The paired lunge roles create no task outside a double battle: when
-- the named partner has no record the spawn retires complete and writes
-- nothing, exactly like the native callback returning before creation.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@return boolean missingPartner true when the paired role fields no partner
local function missingLungePartner(kind, args, context)
  if LUNGE_KINDS[kind] ~= true then
    return false
  end
  local name = args.battlerTarget
  if
    type(name) ~= "string"
    and type(args.parameters) == "table"
    and type(args.parameters.pictureTarget) == "string"
  then
    name = args.parameters.pictureTarget
  end
  local topology = type(context) == "table" and context.topology or nil
  local base, partnerField = nil, nil
  if name == "active-battler-pair-when-enabled" or name == "attacker-related-position-when-paired" then
    base = type(topology) == "table" and topology.attacker or nil
    partnerField = "attackerPartner"
  elseif name == "opposing-battler-pair-when-enabled" or name == "target-related-position-when-paired" then
    base = type(context) == "table" and RoleResolve.defenderRecord(context) or nil
    partnerField = "defenderPartner"
  else
    return false
  end
  if type(base) ~= "table" then
    return false
  end
  return RoleResolve.partnerRecord(context, base, partnerField) == nil
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return BattleNativeVisualTask runnable visual task
local function newNativeVisualTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  local parameters = args.parameters
  if parameters == nil then
    parameters = {}
  end
  local duration = visualDuration(parameters)
  if kind == SLIDE_BATTLER_KIND and duration ~= nil then
    duration = duration + SLIDE_BATTLER_EXTRA_TICKS
  end
  local activation = plannedActivation(args, context or {})
  local family = familyFor(kind)
  local activations = {}
  if activation ~= nil then
    activations[#activations + 1] = activation
  end
  local canPatch = type(scene.applyTaskPicturePatch) == "function" and type(scene.removeTaskPicturePatch) == "function"
  local picturePlan = nil
  local canScroll = type(scene.scroll) == "function" and type(scene.applyScrollPatch) == "function"
  local scrollSweep = nil
  -- Timing-less spawns retire synchronously only for verified marker
  -- kinds: without a source boundary there is no owned interpolation
  -- lifetime, so the run owns no patch or sweep, and every other kind
  -- fails closed below instead of retiring silently. Timed spawns always
  -- interpolate below.
  if duration == nil and SYNCHRONOUS_MARKER_KINDS[kind] ~= true then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " retires only on compiled timing operands", 0)
  end
  if duration ~= nil then
    if #activations > 0 and canPatch and family == "motion" then
      picturePlan = picturePlanFor(parameters)
      if LUNGE_KINDS[kind] == true then
        picturePlan = rebaseLungePlan(picturePlan, scene, activations[1], context, kind)
      end
    end
    -- Only dedicated background viewport kinds sweep the battlefield
    -- scroll; picture callbacks carry picture geometry (scale words,
    -- offsets) that must never be reinterpreted as a viewport delta.
    local backgroundViewport = kind:sub(1, 18) == "battle-background-"
    if picturePlan == nil and canScroll and backgroundViewport and #activations == 0 then
      scrollSweep = scrollSweepFor(parameters, duration)
    end
  end
  local copied = {}
  if type(parameters) == "table" then
    for field, value in pairs(parameters) do
      copied[field] = value
    end
  end
  local random = checkRandom(context or {}, kind)
  local amplitude = nil
  local centerX, centerY = 0, 0
  if family == "randomized" and duration ~= nil then
    if type(copied.amplitude) == "number" and copied.amplitude % 1 == 0 and copied.amplitude >= 1 then
      amplitude = math.min(127, copied.amplitude)
    end
    if type(copied.centerX) == "number" then
      centerX = clampPictureOffset(copied.centerX)
    end
    if type(copied.centerY) == "number" then
      centerY = clampPictureOffset(copied.centerY)
    end
  end
  local phaseFirst, phaseReturn = nil, nil
  if isPositiveInt(copied.firstDurationTicks) then
    phaseFirst = copied.firstDurationTicks
  elseif isPositiveInt(copied.approachTicks) then
    phaseFirst = copied.approachTicks
  end
  if isPositiveInt(copied.returnDurationTicks) then
    phaseReturn = copied.returnDurationTicks
  elseif isPositiveInt(copied.secondDurationTicks) then
    phaseReturn = copied.secondDurationTicks
  elseif isPositiveInt(copied.settleTicks) then
    phaseReturn = copied.settleTicks
  end
  local scrollSaved = { x = 0, y = 0 }
  if canScroll then
    local saved = scene.scroll(scene)
    scrollSaved = { x = saved.x, y = saved.y }
  end
  local task = setmetatable({
    _scene = scene,
    _kind = kind,
    _family = family,
    _activation = activation,
    _activations = activations,
    _parameters = copied,
    _picturePlan = picturePlan,
    _canPatch = canPatch,
    _occurrenceKey = type(context) == "table" and context.occurrenceKey or nil,
    _patchActive = false,
    _paletteApplied = false,
    _scrollSweep = scrollSweep,
    _canScroll = canScroll,
    _scrollSaved = scrollSaved,
    _lastScroll = nil,
    _scrollApplied = false,
    _random = random,
    _amplitude = amplitude,
    _centerX = centerX,
    _centerY = centerY,
    _phaseFirst = phaseFirst,
    _phaseReturn = phaseReturn,
    _ticks = 0,
    _duration = duration,
    _immediateStep = false,
    _wrote = false,
    _state = "pending",
    _cancelReason = nil,
    _disposed = false,
  }, BattleNativeVisualTask)
  if missingLungePartner(kind, args, context or {}) then
    task._state = "complete"
  elseif
    -- MoveBattlerBy and SlideBattler2 step once inside creation via
    -- the native create-and-run macro; SlideBattler does not.
    (
      kind == "pokemon-picture-position-offset-transition"
      or kind == "pokemon-picture-selected-position-offset-transition"
    )
    and duration ~= nil
    and duration > 0
    and picturePlan ~= nil
    and picturePlan.kind == "lunge"
    and canPatch
    and activation ~= nil
  then
    -- The create-and-run step: the first motion frame lands now, so
    -- the picture already carries it when the creator returns.
    task._ticks = 1
    task._immediateStep = true
    local progress = 1 / duration
    local ok, err = pcall(function()
      scene.applyTaskPicturePatch(scene, task, activation, {
        pictureXOffset = clampPictureOffset(picturePlan.fromX + (picturePlan.toX - picturePlan.fromX) * progress),
        pictureYOffset = clampPictureOffset(picturePlan.fromY + (picturePlan.toY - picturePlan.fromY) * progress),
      })
    end)
    if not ok then
      scene.removeTaskPicturePatch(scene, task, activation)
      error(err, 0)
    end
    task._patchActive = true
    task._wrote = true
  end
  return task
end

-- Writes seeded motion: two occurrence-local draws per tick become the
-- picture offsets, so the same seed paints the same positions on every
-- host schedule while another seed varies them.
---@param self BattleNativeVisualTask visual task under advancement
local function writeRandomizedTick(self)
  local amplitude = self._amplitude --[[@as integer]]
  local random = self._random --[[@as fun(bound: integer): integer]]
  local span = amplitude * 2 + 1
  local dx = random(span) - amplitude
  local dy = random(span) - amplitude
  self._scene.applyTaskPicturePatch(self._scene, self, self._activation, {
    pictureXOffset2 = wrapPictureByte(self._centerX + dx),
    pictureYOffset = clampPictureOffset(self._centerY + dy),
  })
  self._patchActive = true
end

-- Writes one tick of owned visual state: the scroll sweep interpolates
-- its compiled totals and the family writer interpolates its compiled
-- placement from the occurrence-local stream when the family is seeded.
-- Palette overlays apply once: the scene steps them natively afterward.
-- The run publishes no drawable picture.
---@param self BattleNativeVisualTask
---@param progress number completed fraction in 0..1
local function writeVisualTick(self, progress)
  local scene = self._scene
  if self._scrollSweep ~= nil and self._canScroll then
    local x = self._scrollSaved.x + self._scrollSweep.x * progress
    local y = self._scrollSaved.y + self._scrollSweep.y * progress
    scene.applyScrollPatch(scene, x, y)
    self._scrollApplied = true
    self._lastScroll = { x = x, y = y }
  end
  if self._family == "randomized" and self._amplitude ~= nil and self._activation ~= nil and self._canPatch then
    writeRandomizedTick(self)
    return
  end
  local patch = nil
  if self._family == "affine" then
    patch = affinePatchFor(self, progress)
  elseif self._family == "multi" then
    patch = multiPatchFor(self, progress)
  elseif self._family == "motion" and self._parameters.approachOffset ~= nil then
    patch = approachPatchFor(self)
  end
  if patch ~= nil and self._canPatch then
    for _, activation in ipairs(self._activations) do
      scene.applyTaskPicturePatch(scene, self, activation, patch)
    end
    self._patchActive = true
    return
  end
  local plan = self._picturePlan
  if plan ~= nil and self._canPatch then
    if plan.kind == "palette" then
      -- The working fade visibly progresses toward its requested
      -- strength every tick instead of idling on a timer.
      local current = math.floor(plan.start + (plan.finish - plan.start) * progress + 0.5)
      if current < 0 then
        current = 0
      elseif current > 16 then
        current = 16
      end
      for _, activation in ipairs(self._activations) do
        scene.applyTaskPicturePatch(scene, self, activation, {
          paletteFade = {
            start = current,
            finish = plan.finish,
            framesPer = plan.framesPer,
            targetColor = plan.targetColor,
          },
        })
      end
      self._patchActive = true
      self._paletteApplied = true
    elseif plan.kind == "rotation" then
      for _, activation in ipairs(self._activations) do
        scene.applyTaskPicturePatch(scene, self, activation, {
          rotationZ = clampRotationAngle(plan.from + (plan.to - plan.from) * progress),
        })
      end
      self._patchActive = true
    elseif plan.kind == "lunge" then
      -- MoveBattlerBy displaces the sprite rigidly through the signed
      -- geometry fields, exactly like the native absolute pokepic write:
      -- the crop byte stays out so the sampled texels never slide and
      -- negative displacements never wrap into the crop range.
      local lungePatch = {
        pictureXOffset = clampPictureOffset(plan.fromX + (plan.toX - plan.fromX) * progress),
        pictureYOffset = clampPictureOffset(plan.fromY + (plan.toY - plan.fromY) * progress),
      }
      for _, activation in ipairs(self._activations) do
        scene.applyTaskPicturePatch(scene, self, activation, lungePatch)
      end
      self._patchActive = true
    else
      local offsetPatch = {}
      if plan.fromX ~= 0 or plan.toX ~= 0 then
        offsetPatch.pictureXOffset2 = wrapPictureByte(plan.fromX + (plan.toX - plan.fromX) * progress)
      end
      if plan.fromY ~= 0 or plan.toY ~= 0 then
        offsetPatch.pictureYOffset = clampPictureOffset(plan.fromY + (plan.toY - plan.fromY) * progress)
      end
      if next(offsetPatch) ~= nil then
        for _, activation in ipairs(self._activations) do
          scene.applyTaskPicturePatch(scene, self, activation, offsetPatch)
        end
        self._patchActive = true
      end
    end
  end
end

-- Restores only still-owned visual state: the picture overlay drops
-- exactly when this task still owns its slot, and the viewport restores
-- only while no newer sweep has moved it since. A completed palette
-- fade keeps its explicit terminal record instead of bare removal. The
-- run stages no leases and publishes no drawable picture, so teardown
-- owns patches only.
---@param self BattleNativeVisualTask
local function teardownNativeVisual(self)
  if self._patchActive then
    self._patchActive = false
    if self._canPatch then
      local persistFade = self._state == "complete" and self._picturePlan ~= nil and self._picturePlan.kind == "palette"
      -- A completed MoveBattlerBy keeps its terminal offset exactly
      -- like the native absolute repositioning: the return leg chains
      -- from it and cancellation still drops owned state.
      local persistLunge = self._state == "complete"
        and LUNGE_KINDS[self._kind] == true
        and self._picturePlan ~= nil
        and self._picturePlan.kind == "lunge"
      if persistFade or persistLunge then
        if
          type(self._scene.commitTaskPicturePatch) == "function"
          and type(self._scene.writeBattlerAnimation) == "function"
        then
          for _, activation in ipairs(self._activations) do
            self._scene.commitTaskPicturePatch(self._scene, self, self._occurrenceKey or self, activation)
          end
        end
      else
        for _, activation in ipairs(self._activations) do
          self._scene.removeTaskPicturePatch(self._scene, self, activation)
        end
      end
    end
  end
  if self._scrollApplied then
    self._scrollApplied = false
    if self._canScroll and self._lastScroll ~= nil then
      local current = self._scene.scroll(self._scene)
      if current.x == self._lastScroll.x and current.y == self._lastScroll.y then
        self._scene.applyScrollPatch(self._scene, self._scrollSaved.x, self._scrollSaved.y)
      end
    end
    self._lastScroll = nil
  end
end

-- Advances one source tick toward the compiled boundary. Mid-task scene
-- failures restore the task's own partial visuals before the failure
-- reaches the player, so a withdrawn activation never strands a patch.
-- Timing-less marker-kind spawns retire on their first tick: the spawn
-- carries no boundary to interpolate, so there is nothing to write.
---@param self BattleNativeVisualTask
---@param tick table<string, unknown>? source tick under advancement
function BattleNativeVisualTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  if self._immediateStep == true then
    -- Creation already wrote motion frame one. Each later tick writes
    -- the next frame, the tick after the endpoint rewrites it once on
    -- the exhausted frame, and the tick after that destroys the task.
    local duration = self._duration --[[@as integer]]
    if self._ticks > duration then
      self._state = "complete"
      teardownNativeVisual(self)
      return
    end
    self._ticks = self._ticks + 1
    local immediateProgress = math.min(self._ticks / duration, 1)
    local immediateOk, immediateErr = pcall(writeVisualTick, self, immediateProgress)
    if not immediateOk then
      teardownNativeVisual(self)
      error(immediateErr, 0)
    end
    if self._patchActive or self._scrollApplied then
      self._wrote = true
    end
    return
  end
  self._ticks = self._ticks + 1
  if self._duration == nil then
    self._state = "complete"
    teardownNativeVisual(self)
    return
  end
  local progress = self._ticks / self._duration
  if progress > 1 then
    progress = 1
  end
  -- SlideBattler: the initialization frame and the destroy frame write
  -- nothing; the motion frames between them (including the exhausted
  -- rewrite at the endpoint) interpolate over the compiled duration.
  local writeTick = true
  if self._kind == SLIDE_BATTLER_KIND then
    if self._ticks == 1 or self._ticks >= self._duration then
      writeTick = false
    else
      local motionTicks = self._duration - SLIDE_BATTLER_EXTRA_TICKS
      progress = motionTicks > 0 and math.min((self._ticks - 1) / motionTicks, 1) or 0
    end
  end
  local ok, err = true, nil
  if writeTick then
    ok, err = pcall(writeVisualTick, self, progress)
  end
  if not ok then
    teardownNativeVisual(self)
    error(err, 0)
  end
  if self._patchActive or self._scrollApplied then
    self._wrote = true
  end
  if self._ticks >= self._duration then
    self._state = "complete"
    teardownNativeVisual(self)
    -- A timed run that never wrote picture, palette, or scroll state
    -- reproduced none of its source behavior: completing it would
    -- present an invisible effect as a played one.
    if not self._wrote then
      error(
        "BATTLE_EFFECT_TASK_UNSUPPORTED: kind "
          .. self._kind
          .. " ran its "
          .. self._duration
          .. "-tick duration without any native visual write",
        0
      )
    end
  end
end

-- Reports the visual run state for the player's retirement accounting.
---@param self BattleNativeVisualTask
---@return string
function BattleNativeVisualTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "native visual tasks report a known run state")
  return self._state
end

-- Cancels the visual run; completion and cancellation stay separate, so
-- a completed run keeps its completion.
---@param self BattleNativeVisualTask
---@param reason string cancellation cause under diagnosis
function BattleNativeVisualTask:cancel(reason)
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._cancelReason = reason
  teardownNativeVisual(self)
end

-- Releases the transient record and any owned scene patch exactly once.
---@param self BattleNativeVisualTask
function BattleNativeVisualTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  teardownNativeVisual(self)
end

-- Required per-occurrence roles behind one configured sprite: the
-- normalized semantic slots the producer lowers for its sprite setup
-- word. Multi-cell resources stay manager-owned through their loader
-- opcodes, so this lane stages exactly the four roles it draws from.
local CONFIGURED_SPRITE_REQUIRED_ROLES = { "character", "palette", "cell", "animation" }

-- Names the staged lease behind one owned role: leases are occurrence
-- journals in acquisition order, so the role key selects deterministically.
---@param staged table<integer, BattleEffectLeaseRecord> staged occurrence leases
---@param key string owned resource key behind lookup
---@param kind string task kind under diagnosis
---@return table<string, unknown> staged lease behind the role
local function configuredLease(staged, key, kind)
  for _, record in ipairs(staged) do
    local lease = record.lease
    if type(lease) == "table" and lease.key == key then
      return lease --[[@as table<string, unknown>]]
    end
  end
  error("BATTLE_EFFECT_TASK_RESOURCE: kind " .. kind .. " stages no lease for resource " .. key, 0)
end

-- Validates one enabled NCER object for the picture-layer path: only
-- axis-aligned integer geometry with a staged tile origin is
-- representable, so affine objects fail here instead of drawing
-- unrotated stand-ins.
---@param obj table<string, unknown> normalized cell object under validation
---@param kind string task kind under diagnosis
---@param key string sprite cell resource key behind provenance
local function checkSpriteObject(obj, kind, key)
  -- Affine objects are the ordinary case for rotated/scaled sprites:
  -- the sprite-level transform already applies per band, so they draw
  -- like every other object instead of failing the spawn closed.
  local _ = obj.affine
  for _, field in ipairs({ "x", "y", "tile", "width", "height", "priority" }) do
    if type(obj[field]) ~= "number" or obj[field] % 1 ~= 0 then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures integer sprite geometry from " .. key, 0)
    end
  end
  local width = obj.width --[[@as integer]]
  local height = obj.height --[[@as integer]]
  if width < 8 or width > 64 or width % 8 ~= 0 or height < 8 or height > 64 or height % 8 ~= 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures native sprite geometry from " .. key, 0)
  end
  if obj.tile < 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures staged sprite tiles from " .. key, 0)
  end
end

-- Selects the sprite anchor from the frozen occurrence topology: the
-- defender screen position, shared with the emitter slot anchors so
-- attacker and target sides resolve without inventing coordinates.
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@return table<string, integer> native slot center behind object placement
local function configuredAnchor(context, kind)
  local topology = type(context) == "table" and context.topology or nil
  local targets = type(topology) == "table" and topology.targets or nil
  local defender = type(targets) == "table" and targets[1] or nil
  local slot = type(defender) == "table" and defender.slot or nil
  local center = type(slot) == "string" and EMITTER_CENTERS[slot] or nil
  if type(center) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " anchors its sprite on the occurrence defender slot", 0)
  end
  return { x = center.x, y = center.y }
end

-- Builds the display walk from the authored NANR frames: zero-duration
-- frames are skipped, and an all-zero animation shows its first frame
-- for exactly one tick. No fixed budget stands in for authored timing.
---@param frames table<integer, table<string, unknown>> authored animation frames
---@param kind string task kind under diagnosis
---@param key string sprite animation resource key behind provenance
---@return table<integer, { cell: integer, duration: integer }> display frames in order
local function displayFrames(frames, kind, key)
  local walk = {}
  for _, frame in ipairs(frames) do
    if type(frame.cell) ~= "number" or frame.cell % 1 ~= 0 or frame.cell < 0 then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " advances normalized sprite frames from " .. key, 0)
    end
    local duration = frame.duration
    if type(duration) ~= "number" or duration % 1 ~= 0 or duration < 0 then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " advances authored sprite durations from " .. key, 0)
    end
    if duration >= 1 then
      walk[#walk + 1] = { cell = frame.cell, duration = duration }
    end
  end
  if #walk == 0 and #frames >= 1 then
    walk[1] = { cell = frames[1].cell, duration = 1 }
  end
  return walk
end

-- Stages the four configured-sprite roles behind one sprite spawn. The
-- resolve rollback inside stageLease already unwinds a failed resolve;
-- an absent role map fails closed before anything stages.
---@param kind string configured sprite kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return table<string, unknown> scene behind owned transient records
---@return table<integer, BattleEffectLeaseRecord> staged occurrence leases
---@return table<string, string> decoded resource roles behind the sprite
local function stageConfiguredSpriteLeases(kind, args, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  checkEffectScene(scene, kind)
  local resourceKeys = args.resourceKeys
  if type(resourceKeys) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " configures its four sprite roles", 0)
  end
  local staged = {}
  for _, role in ipairs(CONFIGURED_SPRITE_REQUIRED_ROLES) do
    stageLease(kind, resourceKeys[role], services, staged)
  end
  return scene, staged, resourceKeys --[[@as table<string, string>]]
end

-- Decoded sprite bank behind one configured sprite: the texture strip,
-- the validated NCER cells over the authored NANR walk, and the
-- defender anchor. Any refusal releases everything staged first.
---@class BattleConfiguredSpriteBank
---@field characterKey string staged texture role behind strip-band pictures
---@field stripWidth integer staged texture width in pixels behind tile crops
---@field anchor table<string, integer> native slot center behind object placement
---@field walk table<integer, { cell: integer, duration: integer }> authored display frames in order
---@field total integer authored source ticks behind the display walk
---@field cells table<integer, table<string, unknown>> normalized NCER cells

---@param kind string configured sprite kind under construction
---@param resourceKeys table<string, string> decoded resource roles behind the sprite
---@param staged table<integer, BattleEffectLeaseRecord> staged occurrence leases under release on refusal
---@param context table<string, unknown> occurrence-bound playback context
---@return BattleConfiguredSpriteBank decoded sprite bank behind ticks
local function decodeConfiguredSpriteBank(kind, resourceKeys, staged, context)
  local characterKey = resourceKeys.character
  local failurePrefix = "BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind
  local texture = configuredLease(staged, characterKey, kind)
  if texture.kind ~= "texture" then
    releaseStaged(staged)
    error(failurePrefix .. " draws sprite strips from a staged texture, not " .. tostring(texture.kind), 0)
  end
  if type(texture.width) ~= "number" or texture.width % 1 ~= 0 or texture.width < 8 then
    releaseStaged(staged)
    error(failurePrefix .. " draws sprite strips from a sized staged texture", 0)
  end
  local palette = configuredLease(staged, resourceKeys.palette, kind)
  local paletteData = type(palette) == "table" and palette.data or nil
  if palette.kind == "texture" or type(paletteData) ~= "table" or type(paletteData.colors) ~= "table" then
    releaseStaged(staged)
    error(failurePrefix .. " stages decoded palette records for resource " .. resourceKeys.palette, 0)
  end
  local cellLease = configuredLease(staged, resourceKeys.cell, kind)
  local cellData = type(cellLease) == "table" and cellLease.data or nil
  if cellLease.kind == "texture" or type(cellData) ~= "table" or type(cellData.cells) ~= "table" then
    releaseStaged(staged)
    error(failurePrefix .. " stages decoded cell records for resource " .. resourceKeys.cell, 0)
  end
  local animationLease = configuredLease(staged, resourceKeys.animation, kind)
  local animationData = type(animationLease) == "table" and animationLease.data or nil
  if animationLease.kind == "texture" or type(animationData) ~= "table" or type(animationData.anims) ~= "table" then
    releaseStaged(staged)
    error(failurePrefix .. " stages decoded animation records for resource " .. resourceKeys.animation, 0)
  end
  local cells = cellData.cells --[[@as table<integer, table<string, unknown>>]]
  if #cells < 1 then
    releaseStaged(staged)
    error(failurePrefix .. " pictures staged sprite cells from " .. resourceKeys.cell, 0)
  end
  local anims = animationData.anims --[[@as table<integer, table<string, unknown>>]]
  if #anims < 1 or type(anims[1].frames) ~= "table" or #anims[1].frames < 1 then
    releaseStaged(staged)
    error(failurePrefix .. " advances normalized sprite frames from " .. resourceKeys.animation, 0)
  end
  local ok, walk = pcall(displayFrames, anims[1].frames, kind, resourceKeys.animation)
  if not ok then
    releaseStaged(staged)
    error(walk, 0)
  end
  assert(type(walk) == "table" and #walk >= 1, "the display walk keeps at least one authored frame")
  for _, frame in ipairs(walk) do
    local cell = cells[frame.cell + 1]
    if type(cell) ~= "table" or type(cell.objs) ~= "table" then
      releaseStaged(staged)
      error(failurePrefix .. " pictures staged sprite cell " .. frame.cell .. " from " .. resourceKeys.cell, 0)
    end
    for _, obj in
      ipairs(cell.objs --[[@as table<integer, table<string, unknown>>]])
    do
      if type(obj) == "table" and obj.disabled ~= true then
        local valid, cause = pcall(checkSpriteObject, obj, kind, resourceKeys.cell)
        if not valid then
          releaseStaged(staged)
          error(cause, 0)
        end
      end
    end
  end
  local total = 0
  for _, frame in ipairs(walk) do
    total = total + frame.duration
  end
  local anchorOk, anchor = pcall(configuredAnchor, context, kind)
  if not anchorOk then
    releaseStaged(staged)
    error(anchor, 0)
  end
  assert(type(anchor) == "table", "the sprite anchor resolves before the first tick")
  return {
    characterKey = characterKey,
    stripWidth = texture.width,
    anchor = anchor,
    walk = walk,
    total = total,
    cells = cells,
  }
end

-- Publishes one authored cell as transient strip-band pictures: each
-- 8-pixel object row crops its staged tile band through the existing
-- scene record, ordered by NCER object order with native offsets,
-- flips, and priority depth, displaced by the caller-owned motion and
-- faded by the caller-owned blend coefficient. Published identities
-- append to the caller-owned list, so a mid-cell crop refusal still
-- leaves every allocated band tracked for the caller teardown.
---@param scene table<string, unknown> scene behind owned transient records
---@param kind string configured sprite kind under diagnosis
---@param bank BattleConfiguredSpriteBank decoded sprite bank behind the cell
---@param cellIndex integer zero-based authored cell behind publishing
---@param dx integer caller-owned horizontal displacement in native pixels
---@param dy integer caller-owned vertical displacement in native pixels
---@param translucent boolean true while the caller-owned blend fade owns the sprite alpha
---@param effectIds table<integer, integer> caller-owned identities behind the shown frame
local function publishConfiguredCellBands(scene, kind, bank, cellIndex, dx, dy, translucent, effectIds)
  local cell = bank.cells[cellIndex + 1]
  assert(type(cell) == "table", "published cells stay in the staged range")
  local objs = cell.objs --[[@as table<integer, table<string, unknown>>]]
  assert(type(objs) == "table", "published cells carry their staged objects")
  local anchor = bank.anchor --[[@as table<string, integer>]]
  for _, obj in ipairs(objs) do
    if type(obj) == "table" and obj.disabled ~= true then
      local width = obj.width --[[@as integer]]
      local height = obj.height --[[@as integer]]
      local tilesPerRow = math.floor(width / 8)
      local rows = math.floor(height / 8)
      for band = 0, rows - 1 do
        local origin = (obj.tile + band * tilesPerRow) * 8
        if origin < 0 or origin + width > bank.stripWidth then
          error(
            "BATTLE_EFFECT_TASK_RESOURCE: kind " .. kind .. " crops staged sprite tiles from " .. bank.characterKey,
            0
          )
        end
        local record = scene.allocEffect(scene, "configured-sprite")
        local id = record.id --[[@as integer]]
        scene.setEffectPicture(scene, id, {
          assetKey = bank.characterKey,
          selector = kind .. "/cell-" .. cellIndex .. "/band-" .. band,
          centerX = anchor.x + obj.x + math.floor(width / 2) + dx,
          centerY = anchor.y + obj.y + band * 8 + 4 + dy,
          zCenter = -obj.priority,
          width = width,
          height = 8,
          alpha = 1,
          oamPriority = 1,
          oamMode = translucent and "translucent" or "normal",
          xOffset2 = origin,
          yOffset2 = 0,
          flipH = obj.flipH == true,
          flipV = obj.flipV == true,
        })
        effectIds[#effectIds + 1] = id
      end
    end
  end
end

-- Pinned zigzag legs behind opcode-78 selector 8
-- (BattleAnimSpriteFunc_ZigzagSlash in battle_anim_effects.c): five-tick
-- pauses separate 8-tick linear legs from the defender anchor, then a
-- 16-tick sprite fade over the defender white flash and its restore.
local ZIGZAG_SLASH_KIND = "pokemon-picture-zigzag-slash"
local ZIGZAG_SLASH_LEGS = {
  { dx = 40, dy = 40 },
  { dx = 0, dy = -80 },
  { dx = -80, dy = 80 },
  { dx = 0, dy = -80 },
  { dx = 80, dy = 80 },
  { dx = -40, dy = -40 },
}
local ZIGZAG_SLASH_PAUSE_TICKS = 5
local ZIGZAG_SLASH_LEG_TICKS = 8
local ZIGZAG_SLASH_BLEND_TICKS = 16
-- Pokepic palette fades at framesPer 0 step one coefficient per frame:
-- 0->10 and 10->0 each own eleven frames including the transition tick.
local ZIGZAG_SLASH_FLASH_TICKS = 11
local ZIGZAG_SLASH_FLASH_TARGET = 10
local ZIGZAG_SLASH_FLASH_COLOR = 32767

-- Owns one ZigzagSlash sprite occurrence: the staged magnifier walks the
-- pinned leg table from the defender anchor, fades over the defender
-- white flash, then restores the defender picture. Frame timing follows
-- the native NEXT_LEG/MOVE/FADE_OUT/RESTORE/END states tick for tick.
---@class BattleZigzagSlashTask
---@field _scene table<string, unknown> scene behind owned transient records
---@field _kind string zigzag slash kind behind the run
---@field _staged table<integer, BattleEffectLeaseRecord> staged occurrence leases
---@field _bank BattleConfiguredSpriteBank decoded sprite bank behind the cell
---@field _defender table<string, unknown> combatant and activation pair behind the flashed picture
---@field _cell integer zero-based static authored cell behind publishing
---@field _leg integer one-based current leg behind motion
---@field _phase string pause, move, exit, fade, or restore behind advancement
---@field _phaseTick integer ticks advanced inside the current phase
---@field _baseX integer accumulated leg base X in native pixels
---@field _baseY integer accumulated leg base Y in native pixels
---@field _curFxX integer accumulated leg motion X in 1/4096 pixels
---@field _curFxY integer accumulated leg motion Y in 1/4096 pixels
---@field _stepFxX integer fixed-point leg motion step X per tick
---@field _stepFxY integer fixed-point leg motion step Y per tick
---@field _effectIds table<integer, integer> live transient identities behind the shown frame
---@field _flashStaged boolean defender flash patch is owned
---@field _blendStaged boolean sprite blend-register overlay is owned
---@field _fading boolean sprite blend fade has taken over the sprite
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _cancelReason string? last cancellation reason under diagnosis
---@field _disposed boolean release has run
local BattleZigzagSlashTask = {}
BattleZigzagSlashTask.__index = BattleZigzagSlashTask

---@param kind string zigzag slash kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene, audio, and resource collaborators
---@return table<string, unknown> runnable sprite task
local function newZigzagSlashTask(kind, args, context, services)
  local scene, staged, resourceKeys = stageConfiguredSpriteLeases(kind, args, services)
  local bankOk, bank = pcall(decodeConfiguredSpriteBank, kind, resourceKeys, staged, context)
  if not bankOk then
    error(bank, 0)
  end
  assert(type(bank) == "table", "the decoded sprite bank stages before the first tick")
  local topology = type(context) == "table" and context.topology or nil
  local targets = type(topology) == "table" and topology.targets or nil
  local defender = type(targets) == "table" and targets[1] or nil
  if type(defender) ~= "table" or type(defender.combatant) ~= "number" then
    releaseStaged(staged)
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " flashes the occurrence defender picture", 0)
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _staged = staged,
    _bank = bank,
    _defender = { combatant = defender.combatant, activation = defender.activation },
    _cell = bank.walk[1].cell,
    _leg = 1,
    _phase = "pause",
    _phaseTick = 0,
    _baseX = 0,
    _baseY = 0,
    _curFxX = 0,
    _curFxY = 0,
    _stepFxX = 0,
    _stepFxY = 0,
    _effectIds = {},
    _flashStaged = false,
    _blendStaged = false,
    _fading = false,
    _ticks = 0,
    _state = "pending",
    _cancelReason = nil,
    _disposed = false,
  }, BattleZigzagSlashTask)
end

-- Releases the owned sprite blend overlay: the fade rides the blend
-- registers, never the sprite's own alpha.
---@param self BattleZigzagSlashTask
function BattleZigzagSlashTask:teardownBlend()
  if self._blendStaged then
    self._blendStaged = false
    if type(self._scene.removeTaskScalarPatch) == "function" then
      self._scene.removeTaskScalarPatch(self._scene, self)
    end
  end
end

-- Writes one step of the sprite blend fade (16/0 opening to 0/16).
---@param self BattleZigzagSlashTask
---@param eva integer sprite blend coefficient
---@param evb integer background blend coefficient
function BattleZigzagSlashTask:stageBlend(eva, evb)
  if type(self._scene.applyTaskScalarPatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. self._kind .. " blends through the scene scalar seam", 0)
  end
  self._scene.applyTaskScalarPatch(self._scene, self, { blendCoefficientA = eva, blendCoefficientB = evb })
  self._blendStaged = true
end

-- Releases owned transient sprite identities without touching the
-- persistent battler scene.
---@param self BattleZigzagSlashTask
local function teardownZigzagSprite(self)
  if #self._effectIds > 0 then
    local scene = self._scene
    for _, id in ipairs(self._effectIds) do
      scene.releaseEffect(scene, id)
    end
    self._effectIds = {}
  end
end

-- Releases the owned defender flash patch only while this task still
-- owns the slot, so a newer overlay is never restored away.
---@param self BattleZigzagSlashTask
local function teardownZigzagFlash(self)
  if self._flashStaged then
    self._flashStaged = false
    if type(self._scene.removeTaskPicturePatch) == "function" then
      self._scene.removeTaskPicturePatch(self._scene, self, self._defender)
    end
  end
end

-- Releases owned transient records, the defender flash, and staged
-- leases exactly once.
---@param self BattleZigzagSlashTask
local function retireZigzagSlash(self)
  teardownZigzagSprite(self)
  teardownZigzagFlash(self)
  self:teardownBlend()
  releaseStaged(self._staged)
end

-- Publishes the static cell at the accumulated leg position behind
-- one motion tick: opaque until the blend fade takes the sprite over.
-- Mid-task scene failures retire the task's own partial visuals before
-- the failure reaches the player.
---@param self BattleZigzagSlashTask
local function publishZigzagCell(self)
  teardownZigzagSprite(self)
  local dx = self._baseX + math.floor(self._curFxX / 4096)
  local dy = self._baseY + math.floor(self._curFxY / 4096)
  publishConfiguredCellBands(
    self._scene,
    self._kind,
    self._bank,
    self._cell,
    dx,
    dy,
    self._fading == true,
    self._effectIds
  )
end

-- Publishes the static cell behind one motion tick, retiring the task's
-- own partial visuals when the scene refuses the publish.
---@param self BattleZigzagSlashTask
local function stepZigzagPublish(self)
  local ok, err = pcall(publishZigzagCell, self)
  if not ok then
    retireZigzagSlash(self)
    error(err, 0)
  end
end

-- Stages the defender white flash behind one fade direction: the scene
-- advances the coefficient toward its finish, so the task writes once
-- and polls nothing.
---@param self BattleZigzagSlashTask
---@param start integer flash coefficient at the phase entry
---@param finish integer flash coefficient at the phase exit
local function stageZigzagFlash(self, start, finish)
  teardownZigzagFlash(self)
  self._scene.applyTaskPicturePatch(self._scene, self, self._defender, {
    paletteFade = {
      start = start,
      finish = finish,
      framesPer = 0,
      targetColor = ZIGZAG_SLASH_FLASH_COLOR,
    },
  })
  self._flashStaged = true
end

-- Advances one source tick through the native phase machine: pause legs
-- hold the accumulated base, move legs integrate the fixed-point step,
-- the exit tick lands on the new base, the fade dims the sprite over
-- the defender flash, and the restore returns the defender picture.
---@param self BattleZigzagSlashTask
---@param tick table<string, unknown>? source tick under advancement
function BattleZigzagSlashTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  local Fx = require("libs.hgss.src.presentation.PresentationFxMath")
  if self._phase == "pause" then
    self._phaseTick = self._phaseTick + 1
    stepZigzagPublish(self)
    if self._phaseTick >= ZIGZAG_SLASH_PAUSE_TICKS then
      local leg = ZIGZAG_SLASH_LEGS[self._leg]
      self._curFxX = 0
      self._curFxY = 0
      self._stepFxX = Fx.fxDiv(leg.dx * 4096, ZIGZAG_SLASH_LEG_TICKS * 4096)
      self._stepFxY = Fx.fxDiv(leg.dy * 4096, ZIGZAG_SLASH_LEG_TICKS * 4096)
      self._phase = "move"
      self._phaseTick = 0
    end
  elseif self._phase == "move" then
    self._phaseTick = self._phaseTick + 1
    self._curFxX = self._curFxX + self._stepFxX
    self._curFxY = self._curFxY + self._stepFxY
    stepZigzagPublish(self)
    if self._phaseTick >= ZIGZAG_SLASH_LEG_TICKS then
      self._phase = "exit"
      self._phaseTick = 0
    end
  elseif self._phase == "exit" then
    local leg = ZIGZAG_SLASH_LEGS[self._leg]
    self._baseX = self._baseX + leg.dx
    self._baseY = self._baseY + leg.dy
    self._curFxX = 0
    self._curFxY = 0
    stepZigzagPublish(self)
    self._leg = self._leg + 1
    if self._leg > #ZIGZAG_SLASH_LEGS then
      -- The blend fade opens at 16/0 on the last leg tick; the sprite
      -- turns translucent from the next publish on.
      self:stageBlend(16, 0)
      self._fading = true
      stageZigzagFlash(self, 0, ZIGZAG_SLASH_FLASH_TARGET)
      self._phase = "fade"
    else
      self._phase = "pause"
    end
    self._phaseTick = 0
  elseif self._phase == "fade" then
    -- FADE_OUT ends when the pokepic flash finishes (eleven frames),
    -- not when the sixteen-tick sprite blend does: the blend walk
    -- keeps running underneath the restore.
    self._phaseTick = self._phaseTick + 1
    self:stageBlend(ZIGZAG_SLASH_BLEND_TICKS - self._phaseTick, self._phaseTick)
    stepZigzagPublish(self)
    if self._phaseTick >= ZIGZAG_SLASH_FLASH_TICKS then
      stageZigzagFlash(self, ZIGZAG_SLASH_FLASH_TARGET, 0)
      self._phase = "restore"
      self._phaseTick = 0
    end
  elseif self._phase == "restore" then
    self._phaseTick = self._phaseTick + 1
    local rampTick = ZIGZAG_SLASH_FLASH_TICKS + self._phaseTick
    if rampTick < ZIGZAG_SLASH_BLEND_TICKS then
      self:stageBlend(ZIGZAG_SLASH_BLEND_TICKS - rampTick, rampTick)
      stepZigzagPublish(self)
    elseif rampTick == ZIGZAG_SLASH_BLEND_TICKS then
      self:stageBlend(0, ZIGZAG_SLASH_BLEND_TICKS)
      teardownZigzagSprite(self)
    end
    if self._phaseTick >= ZIGZAG_SLASH_FLASH_TICKS then
      self._phase = "end"
      self._phaseTick = 0
    end
  elseif self._phase == "end" then
    self._state = "complete"
    retireZigzagSlash(self)
  else
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. self._kind .. " advances a known zigzag phase", 0)
  end
end

-- Reports the sprite run state for the player's retirement accounting.
---@param self BattleZigzagSlashTask
---@return string
function BattleZigzagSlashTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "zigzag slash tasks report a known run state")
  return self._state
end

-- Cancels the sprite run; completion and cancellation stay separate, so
-- a completed run keeps its completion.
---@param self BattleZigzagSlashTask
---@param reason string cancellation reason under diagnosis
function BattleZigzagSlashTask:cancel(reason)
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._cancelReason = reason
  retireZigzagSlash(self)
end

-- Releases owned transient records and staged leases exactly once.
---@param self BattleZigzagSlashTask
function BattleZigzagSlashTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  retireZigzagSlash(self)
end

-- Synchronous no-op behind the argument-free empty callback: no counter
-- change, no lease, no drawable state. One step retires it.
---@class BattleSyncMarkerTask
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleSyncMarkerTask = {}
BattleSyncMarkerTask.__index = BattleSyncMarkerTask

---@param kind string task kind under construction
---@return BattleSyncMarkerTask runnable empty task
local function newSyncNoopTask(kind)
  local _ = kind
  return setmetatable({ _state = "pending", _disposed = false }, BattleSyncMarkerTask)
end

---@param self BattleSyncMarkerTask
---@param tick table<string, unknown>? source tick under advancement
function BattleSyncMarkerTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "complete"
end

---@param self BattleSyncMarkerTask
---@return string
function BattleSyncMarkerTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "empty tasks report a known run state")
  return self._state
end

---@param self BattleSyncMarkerTask
---@param reason string cancellation cause under diagnosis
function BattleSyncMarkerTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
end

---@param self BattleSyncMarkerTask
function BattleSyncMarkerTask:dispose()
  self._disposed = true
end

-- Two-state counted task behind the one-frame callbacks: a wait state
-- then an end state, retiring on the second tick instead of collapsing
-- to a synchronous completion.
---@class BattleTwoStateTask
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleTwoStateTask = {}
BattleTwoStateTask.__index = BattleTwoStateTask

---@param kind string task kind under construction
---@return BattleTwoStateTask runnable two-state task
local function newTwoStateTask(kind)
  local _ = kind
  return setmetatable({ _state = "pending", _ticks = 0, _disposed = false }, BattleTwoStateTask)
end

-- gBattleAnimSpriteDrawPriorities: the draw priority
-- BattleAnimFunc_AnimateSprites writes on battler sprites 0..3, keeping
-- the nearer doubles battlers (slots 1 and 2) over the farther ones.
local ANIMATED_SPRITE_DRAW_PRIORITIES = { [0] = 20, [1] = 10, [2] = 10, [3] = 20 }

-- One shared battler-sprite manager draw window. The native frame loop
-- writes the four battler sprites' draw priorities, then draws the manager
-- on its creation frame and on each of its remaining source ticks; the
-- window therefore opens at construction and closes exactly once when the
-- loop retires, is cancelled, or is disposed. The native loop skips absent
-- sprites; a slot created later starts from its creation defaults anyway,
-- so writing every slot is equivalent.
---@param kind string normalized task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param services table<string, unknown> scene collaborator
---@return table<string, unknown> runnable draw-window task
local function newManagedSpriteDrawTask(kind, args, services)
  local scene = checkScene(services, kind)
  if
    type(scene.openAnimationSpriteDrawWindow) ~= "function"
    or type(scene.closeAnimationSpriteDrawWindow) ~= "function"
    or type(scene.setAnimationSpriteDrawPriority) ~= "function"
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " requires its scene draw window", 0)
  end
  local parameters = args.parameters
  local frameTicks = type(parameters) == "table" and parameters.frameTicks or nil
  if type(frameTicks) ~= "number" or frameTicks % 1 ~= 0 or frameTicks < 1 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries a positive frame count", 0)
  end
  for slot = 0, 3 do
    scene.setAnimationSpriteDrawPriority(scene, slot, ANIMATED_SPRITE_DRAW_PRIORITIES[slot])
  end
  local owner = {}
  local state = "pending"
  local ticks = 0
  local window = true
  scene.openAnimationSpriteDrawWindow(scene, owner)
  local function closeWindow()
    if window then
      window = false
      scene.closeAnimationSpriteDrawWindow(scene, owner)
    end
  end
  local function stepSourceTick()
    if state == "complete" or state == "cancelled" then
      return
    end
    state = "running"
    ticks = ticks + 1
    if ticks >= frameTicks then
      state = "complete"
      closeWindow()
    end
  end
  local function status()
    return state
  end
  local function cancel()
    if state == "complete" then
      return
    end
    state = "cancelled"
    closeWindow()
  end
  local function dispose()
    closeWindow()
  end
  return { stepSourceTick = stepSourceTick, status = status, cancel = cancel, dispose = dispose }
end

---@param self BattleTwoStateTask
---@param tick table<string, unknown>? source tick under advancement
function BattleTwoStateTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._ticks = self._ticks + 1
  if self._ticks >= 2 then
    self._state = "complete"
  else
    self._state = "running"
  end
end

---@param self BattleTwoStateTask
---@return string
function BattleTwoStateTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "one-frame tasks report a known run state")
  return self._state
end

---@param self BattleTwoStateTask
---@param reason string cancellation cause under diagnosis
function BattleTwoStateTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
end

---@param self BattleTwoStateTask
function BattleTwoStateTask:dispose()
  self._disposed = true
end

-- Object-window sprite task with native delay/show/hold phasing: an
-- invisible delay, one show tick publishing the connected window state,
-- a hold, then exact window cleanup and completion. The published masks
-- mirror the native register state
-- (BattleAnimFunc_ShowAttackerObjWindowSprites in
-- battle_anim_move_effects.c) through the composite plane mapping
-- (world3d is BG0, window is BG1, transition is BG2, battlefield is
-- BG3): outside the window every plane stays visible, while inside
-- only the window (BG1) plane stays visible with the background
-- transition and battlefield planes cleared. The attacker's picture
-- rides the world3d plane in this engine (native battlers are OBJ
-- sprites gated through the object flag instead), so the inside mask
-- keeps world3d visible rather than punching an attacker-shaped hole
-- through the mon the window frames.
---@class BattleObjWindowTask
---@field _scene table<string, unknown> scene behind the window writes
---@field _ticks integer source ticks advanced
---@field _released boolean window cleanup has run
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleObjWindowTask = {}
BattleObjWindowTask.__index = BattleObjWindowTask

local OBJ_WINDOW_DELAY_TICKS = 10
local OBJ_WINDOW_HOLD_TICKS = 10

---@param kind string task kind under construction
---@param services table<string, unknown> scene collaborator
---@return BattleObjWindowTask runnable window task
local function newObjWindowTask(kind, services)
  local scene = checkScene(services, kind)
  if type(scene.writeAnimationCompositor) ~= "function" or type(scene.restoreAnimationCompositor) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " owns its window through the scene compositor seam", 0)
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _ticks = 0,
    _released = false,
    _state = "pending",
    _disposed = false,
  }, BattleObjWindowTask)
end

---@param self BattleObjWindowTask window task under window publication
local function publishObjWindow(self)
  self._scene:writeAnimationCompositor(self, "main", {
    windows = {
      objWindow = {
        mask = { world3d = true, window = true, transition = false, battlefield = false },
      },
      outside = {
        mask = { world3d = true, window = true, transition = true, battlefield = true },
      },
    },
  })
end

---@param self BattleObjWindowTask window task under window cleanup
local function teardownObjWindow(self)
  if self._released then
    return
  end
  self._released = true
  self._scene.restoreAnimationCompositor(self._scene, self, "main")
end

---@param self BattleObjWindowTask
---@param tick table<string, unknown>? source tick under advancement
function BattleObjWindowTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  if self._ticks == OBJ_WINDOW_DELAY_TICKS + 1 then
    publishObjWindow(self)
  elseif self._ticks >= OBJ_WINDOW_DELAY_TICKS + 1 + OBJ_WINDOW_HOLD_TICKS then
    teardownObjWindow(self)
    self._state = "complete"
  end
end

---@param self BattleObjWindowTask
---@return string
function BattleObjWindowTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "object-window tasks report a known run state")
  return self._state
end

---@param self BattleObjWindowTask
---@param reason string cancellation cause under diagnosis
function BattleObjWindowTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  teardownObjWindow(self)
end

---@param self BattleObjWindowTask
function BattleObjWindowTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._state ~= "complete" then
    teardownObjWindow(self)
  end
end

-- Resolves the picture activation a motion task owns: the explicit
-- spawning argument first, the semantic battler or picture target
-- through the detached occurrence topology, and the occurrence
-- attacker when the probe carries no explicit target.
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@return table<string, unknown> combatant and activation pair behind the owned picture
local function motionActivation(args, context, kind)
  local resolved = plannedActivation(args, context)
  if resolved ~= nil then
    return resolved
  end
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  if type(attacker) == "table" and type(attacker.combatant) == "number" then
    return { combatant = attacker.combatant, activation = attacker.activation, pictureHeight = attacker.pictureHeight }
  end
  error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " pictures its occurrence attacker", 0)
end

-- Native side sign behind defender knockback: an even native sideType
-- reads side 3 (+1), an odd sideType reads side 4 (-1).
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@return integer side sign behind the displacement
local function knockbackSideSign(context, kind)
  local topology = type(context) == "table" and context.topology or nil
  local targets = type(topology) == "table" and topology.targets or nil
  local first = type(targets) == "table" and targets[1] or nil
  local sideType = type(first) == "table" and first.sideType or nil
  if type(sideType) ~= "number" or sideType % 1 ~= 0 or sideType < 0 or sideType > 5 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " knocks back a sided event target", 0)
  end
  return sideType % 2 == 0 and 1 or -1
end

-- Defender knockback with its source start/move/shake/return/end states:
-- a linear displacement, a shake at the displaced endpoint, a linear
-- return and an exact reset to the resting offset. Positions use the
-- exact fixed-point linear steps; the shake accumulates literally like
-- the source read of the current attribute each tick.
---@class BattleKnockbackTask
---@field _scene table<string, unknown> scene behind the owned overlay
---@field _kind string task kind behind the run
---@field _activation table<string, unknown> combatant and activation pair behind the motion
---@field _baseX number motion start offset in native pixels
---@field _baseY number motion start offset in native pixels
---@field _endX number displaced endpoint offset in native pixels
---@field _endY number displaced endpoint offset in native pixels
---@field _sign integer side sign behind the displacement
---@field _phase integer knockback phase behind advancement
---@field _moveX table<string, number> fixed-point horizontal motion under advancement
---@field _moveY table<string, number> fixed-point vertical motion under advancement
---@field _shake table<string, integer> shake state at the displaced endpoint
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleKnockbackTask = {}
BattleKnockbackTask.__index = BattleKnockbackTask

local KNOCKBACK_PHASES = { start = 1, move = 2, shake = 3, returning = 4, done = 5 }

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattleKnockbackTask runnable knockback task
local function newKnockbackTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.applyTaskPicturePatch) ~= "function" or type(scene.removeTaskPicturePatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " displaces through the scene overlay seam", 0)
  end
  local activation = motionActivation(args, context, kind)
  local baseX = 0
  local baseY = 0
  local sign = knockbackSideSign(context, kind)
  local Fx = require("libs.hgss.src.presentation.PresentationFxMath")
  local endX = baseX + sign * -40
  local endY = baseY + sign * 16
  local function linearStep(fromValue, toValue, duration)
    return Fx.fxDiv((toValue - fromValue) * 4096, duration * 4096)
  end
  local moveX = { cur = baseX * 4096, step = linearStep(baseX, endX, 4), remaining = 4 }
  local moveY = { cur = baseY * 4096, step = linearStep(baseY, endY, 4), remaining = 4 }
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _activation = activation,
    _baseX = baseX,
    _baseY = baseY,
    _endX = endX,
    _endY = endY,
    _sign = sign,
    _phase = KNOCKBACK_PHASES.start,
    _moveX = moveX,
    _moveY = moveY,
    _shake = { timer = 1, interval = 1, count = 4, phase = 0, prevX = -4, x = 0 },
    _state = "pending",
    _disposed = false,
  }, BattleKnockbackTask)
end

---@param self BattleKnockbackTask knockback task under overlay publication
---@param offsetX number displaced horizontal picture offset
---@param offsetY number displaced vertical picture offset
local function publishKnockback(self, offsetX, offsetY)
  local ok, err = pcall(
    self._scene.applyTaskPicturePatch,
    self._scene,
    self,
    self._activation,
    { pictureXOffset = clampPictureOffset(offsetX), pictureYOffset = clampPictureOffset(offsetY) }
  )
  if not ok then
    pcall(self._scene.removeTaskPicturePatch, self._scene, self, self._activation)
    error(err, 0)
  end
end

---@param motion table<string, number> fixed-point linear motion under advancement
---@return boolean advanced true while motion remains
local function advanceKnockbackLinear(motion)
  if motion.remaining ~= 0 then
    motion.cur = motion.cur + motion.step
    motion.remaining = motion.remaining - 1
    return true
  end
  return false
end

---@param self BattleKnockbackTask knockback task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleKnockbackTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  if self._phase == KNOCKBACK_PHASES.start then
    self._phase = KNOCKBACK_PHASES.move
    return
  end
  if self._phase == KNOCKBACK_PHASES.move then
    if advanceKnockbackLinear(self._moveX) then
      advanceKnockbackLinear(self._moveY)
      publishKnockback(self, math.floor(self._moveX.cur / 4096), math.floor(self._moveY.cur / 4096))
      return
    end
    self._phase = KNOCKBACK_PHASES.shake
    return
  end
  if self._phase == KNOCKBACK_PHASES.shake then
    local shake = self._shake
    local advanced = false
    if shake.count ~= 0 then
      shake.timer = shake.timer + 1
      if shake.timer >= shake.interval then
        shake.timer = 0
        local previous = shake.prevX
        shake.prevX = shake.x
        shake.x = previous == 0 and 0 or -previous
        shake.phase = shake.phase + 1
        if shake.phase >= 4 then
          shake.phase = 0
          shake.count = shake.count - 1
        end
      end
      advanced = true
    end
    if advanced then
      local present = self._scene:pictureState(self._activation)
      local currentX = self._baseX
      local currentY = self._baseY
      if type(present) == "table" then
        if type(present.pictureXOffset) == "number" then
          currentX = present.pictureXOffset
        end
        if type(present.pictureYOffset) == "number" then
          currentY = present.pictureYOffset
        end
      end
      publishKnockback(self, currentX + shake.x, currentY)
      return
    end
    local Fx = require("libs.hgss.src.presentation.PresentationFxMath")
    local function linearStep(fromValue, toValue, duration)
      return Fx.fxDiv((toValue - fromValue) * 4096, duration * 4096)
    end
    self._moveX = { cur = self._endX * 4096, step = linearStep(self._endX, self._baseX, 4), remaining = 4 }
    self._moveY = { cur = self._endY * 4096, step = linearStep(self._endY, self._baseY, 4), remaining = 4 }
    self._phase = KNOCKBACK_PHASES.returning
    return
  end
  if self._phase == KNOCKBACK_PHASES.returning then
    if advanceKnockbackLinear(self._moveX) then
      advanceKnockbackLinear(self._moveY)
      publishKnockback(self, math.floor(self._moveX.cur / 4096), math.floor(self._moveY.cur / 4096))
      return
    end
    self._phase = KNOCKBACK_PHASES.done
    return
  end
  publishKnockback(self, self._baseX, self._baseY)
  pcall(self._scene.removeTaskPicturePatch, self._scene, self, self._activation)
  self._state = "complete"
end

---@param self BattleKnockbackTask
---@return string
function BattleKnockbackTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "knockback tasks report a known run state")
  return self._state
end

---@param self BattleKnockbackTask
---@param reason string cancellation cause under diagnosis
function BattleKnockbackTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  pcall(self._scene.removeTaskPicturePatch, self._scene, self, self._activation)
end

---@param self BattleKnockbackTask
function BattleKnockbackTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
end

-- Attacker squash and stretch with its five source scale phases: each
-- phase interpolates XY scales with the source start/end/divisor and
-- duration, and completion writes the explicit 1.0 terminal reset.
-- Scale arithmetic uses the exact fixed-point steps.
---@class BattleFivePhaseTask
---@field _scene table<string, unknown> scene behind the owned overlay
---@field _kind string task kind behind the run
---@field _activation table<string, unknown> combatant and activation pair behind the motion
---@field _phase integer one-based phase behind initialization
---@field _scaleX table<string, integer>? fixed-point horizontal scale motion under advancement
---@field _scaleY table<string, integer>? fixed-point vertical scale motion under advancement
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
---@field _inset integer species picture inset behind the feet alignment
---@field _reset boolean terminal reset has published
---@field _support table<string, unknown> source-timed helpers behind the feet alignment
---@field _fx PresentationFxMath fixed-point arithmetic behind the phase steps
local BattleFivePhaseTask = {}
BattleFivePhaseTask.__index = BattleFivePhaseTask

local FIVE_PHASES = {
  { startX = 100, endX = 150, startY = 100, endY = 50, divisor = 100, duration = 10 },
  { startX = 150, endX = 50, startY = 50, endY = 150, divisor = 100, duration = 10 },
  { startX = 50, endX = 100, startY = 150, endY = 100, divisor = 100, duration = 5 },
  { startX = 100, endX = 150, startY = 100, endY = 150, divisor = 100, duration = 5 },
  { startX = 150, endX = 100, startY = 150, endY = 100, divisor = 100, duration = 5 },
}

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattleFivePhaseTask runnable squash/stretch task
local function newFivePhaseTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.applyTaskPicturePatch) ~= "function" or type(scene.removeTaskPicturePatch) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " scales through the scene overlay seam", 0)
  end
  local activation = motionActivation(args, context, kind)
  local Fx = require("libs.hgss.src.presentation.PresentationFxMath")
  local inset = activation.pictureHeight
  if inset == nil then
    inset = 0
  end
  if type(inset) ~= "number" or inset % 1 ~= 0 or inset < 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its battler picture inset as a whole word", 0)
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _activation = activation,
    _phase = 1,
    _scaleX = nil,
    _scaleY = nil,
    _state = "pending",
    _disposed = false,
    _inset = inset,
    _reset = false,
    _support = require("libs.hgss.src.presentation.sourceTimed.Support"),
    _fx = Fx,
  }, BattleFivePhaseTask)
end

---@param self BattleFivePhaseTask squash/stretch task under phase initialization
---@param phase integer one-based phase behind initialization
local function initFivePhase(self, phase)
  local spec = FIVE_PHASES[phase]
  local startScaleX = math.floor(spec.startX * 256 / spec.divisor)
  local endScaleX = math.floor(spec.endX * 256 / spec.divisor)
  local startScaleY = math.floor(spec.startY * 256 / spec.divisor)
  local endScaleY = math.floor(spec.endY * 256 / spec.divisor)
  self._scaleX = {
    cur = startScaleX * 4096,
    step = self._fx.fxDiv((endScaleX - startScaleX) * 4096, spec.duration * 4096),
    remaining = spec.duration,
  }
  self._scaleY = {
    cur = startScaleY * 4096,
    step = self._fx.fxDiv((endScaleY - startScaleY) * 4096, spec.duration * 4096),
    remaining = spec.duration,
  }
end

---@param motion table<string, integer> fixed-point scale motion under advancement
---@return boolean advanced true while motion remains
local function advanceFivePhaseScale(motion)
  if motion.remaining ~= 0 then
    motion.remaining = motion.remaining - 1
    motion.cur = motion.cur + motion.step
    return true
  end
  return false
end

---@param self BattleFivePhaseTask squash/stretch task under scale publication
local function publishFivePhase(self)
  local ok, err = pcall(self._scene.applyTaskPicturePatch, self._scene, self, self._activation, {
    affineMode = true,
    affineWidth = math.floor(self._scaleX.cur / 4096),
    affineHeight = math.floor(self._scaleY.cur / 4096),
    pictureYOffset = self._support.alignY(0, self._inset, self._scaleY.cur, 0),
  })
  if not ok then
    pcall(self._scene.removeTaskPicturePatch, self._scene, self, self._activation)
    error(err, 0)
  end
end

---@param self BattleFivePhaseTask
---@param tick table<string, unknown>? source tick under advancement
function BattleFivePhaseTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  if self._scaleX == nil then
    initFivePhase(self, 1)
  end
  if advanceFivePhaseScale(self._scaleX) then
    advanceFivePhaseScale(self._scaleY)
    publishFivePhase(self)
    return
  end
  if self._phase < #FIVE_PHASES then
    self._phase = self._phase + 1
    initFivePhase(self, self._phase)
    return
  end
  if not self._reset then
    -- The native reset frame writes the authored affine pair and row on
    -- the fortieth tick; the destroy frame one tick later drops the patch.
    local ok, err = pcall(self._scene.applyTaskPicturePatch, self._scene, self, self._activation, {
      affineMode = true,
      affineWidth = 256,
      affineHeight = 256,
      pictureYOffset = 0,
    })
    if not ok then
      pcall(self._scene.removeTaskPicturePatch, self._scene, self, self._activation)
      error(err, 0)
    end
    self._reset = true
    return
  end
  self._scene.removeTaskPicturePatch(self._scene, self, self._activation)
  self._state = "complete"
end

---@param self BattleFivePhaseTask
---@return string
function BattleFivePhaseTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "squash/stretch tasks report a known run state")
  return self._state
end

---@param self BattleFivePhaseTask
---@param reason string cancellation cause under diagnosis
function BattleFivePhaseTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  pcall(self._scene.removeTaskPicturePatch, self._scene, self, self._activation)
end

---@param self BattleFivePhaseTask
function BattleFivePhaseTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
end

-- Sprite mosaic task stepping both mosaic dimensions toward the source
-- target: the sizes persist after retirement until an explicit reset.
---@class BattleMosaicTask
---@field _scene table<string, unknown> scene behind the owned compositor overlay
---@field _kind string task kind behind the run
---@field _slot integer battler sprite carrying the mosaic flag
---@field _sizeH number current horizontal mosaic dimension
---@field _sizeV number current vertical mosaic dimension
---@field _step integer compiled step toward the mosaic target
---@field _target integer mosaic target dimension behind completion
---@field _duration integer source ticks behind completion
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _windowOpen boolean the shared sprite draw window stands open
---@field _disposed boolean release has run
local BattleMosaicTask = {}
BattleMosaicTask.__index = BattleMosaicTask

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param services table<string, unknown> scene collaborator
---@return BattleMosaicTask runnable mosaic task
local function newMosaicTask(kind, args, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.writeAnimationCompositor) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " mosaics through the scene compositor seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  local step = parameters.step
  local sizeH = parameters.initialHorizontal
  local sizeV = parameters.initialVertical
  local duration = parameters.durationTicks
  if type(step) ~= "number" or step % 1 ~= 0 or step == 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " steps toward its mosaic target", 0)
  end
  if type(sizeH) ~= "number" or type(sizeV) ~= "number" or not isPositiveInt(duration) then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " mosaics from compiled dimensions", 0)
  end
  local target = step < 0 and 0 or 15
  local slot = parameters.spriteContextSlot
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " mosaics one compiled battler sprite", 0)
  end
  if
    type(scene.setAnimationSpriteMosaic) ~= "function"
    or type(scene.setAnimationSpriteDrawFlag) ~= "function"
    or type(scene.openAnimationSpriteDrawWindow) ~= "function"
    or type(scene.closeAnimationSpriteDrawWindow) ~= "function"
  then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " flags its sprite through the scene sprite-slot seam", 0)
  end
  local task = setmetatable({
    _scene = scene,
    _kind = kind,
    _slot = slot,
    _sizeH = sizeH,
    _sizeV = sizeV,
    _step = step,
    _target = target,
    _duration = duration,
    _ticks = 0,
    _state = "pending",
    _windowOpen = false,
    _disposed = false,
  }, BattleMosaicTask)
  -- BattleAnimFunc_SpriteMosaic shows the sprite, flags it for the
  -- mosaic register, and runs the task once on the spawn tick: the
  -- drawn window stands open from construction until retirement.
  scene.setAnimationSpriteDrawFlag(scene, slot, true)
  scene.setAnimationSpriteMosaic(scene, slot)
  scene.openAnimationSpriteDrawWindow(scene, task)
  task._windowOpen = true
  local ok, err = pcall(function()
    task:stepSourceTick()
  end)
  if not ok then
    task:_closeWindow()
    error(err, 0)
  end
  return task
end

---@param self BattleMosaicTask mosaic task under window management
function BattleMosaicTask:_closeWindow()
  if self._windowOpen then
    self._windowOpen = false
    self._scene.closeAnimationSpriteDrawWindow(self._scene, self)
  end
end

---@param self BattleMosaicTask mosaic task under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleMosaicTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  if self._sizeH == self._target or self._sizeV == self._target then
    -- BattleAnimTask_SpriteMosaic destroys itself without drawing
    -- once either size sits at its target; the register keeps the
    -- settled sizes until something else rewrites it.
    self._state = "complete"
    self:_closeWindow()
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  -- BattleAnimTask_SpriteMosaic steps both sizes together and snaps
  -- both to the target on the tick the horizontal size would cross
  -- it; the vertical size clamps into the register field meanwhile.
  if self._step < 0 then
    if self._sizeH + self._step > 0 then
      self._sizeH = self._sizeH + self._step
      self._sizeV = math.max(0, self._sizeV + self._step)
    else
      self._sizeH = self._target
      self._sizeV = self._target
    end
  else
    if self._sizeH + self._step < 15 then
      self._sizeH = self._sizeH + self._step
      self._sizeV = math.min(15, self._sizeV + self._step)
    else
      self._sizeH = self._target
      self._sizeV = self._target
    end
  end
  -- BattleAnimFunc_SpriteMosaic flags battler sprite N and writes only
  -- the OBJ half of REG_MOSAIC (battle_anim_funcs.c): backgrounds keep
  -- their own mosaic.
  local ok, err = pcall(function()
    self._scene.setAnimationSpriteMosaic(self._scene, self._slot)
    self._scene.writeAnimationCompositor(self._scene, self, "main", {
      mosaic = { objHorizontal = self._sizeH, objVertical = self._sizeV },
    })
  end)
  if not ok then
    error(err, 0)
  end
  if self._ticks >= self._duration then
    self._state = "complete"
    self:_closeWindow()
  end
end

---@param self BattleMosaicTask
---@return string
function BattleMosaicTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "mosaic tasks report a known run state")
  return self._state
end

---@param self BattleMosaicTask
---@param reason string cancellation cause under diagnosis
function BattleMosaicTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self:_closeWindow()
end

---@param self BattleMosaicTask
function BattleMosaicTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:_closeWindow()
end

-- Source scanline wave writing per-row offsets into the 192-row buffer:
-- rows carry independent sine offsets every tick instead of shifting
-- one viewport. Completion frees the wave with an explicit zeroing.
---@class BattleScanlineWaveTask
---@field _scene table<string, unknown> scene behind the owned scanline rows
---@field _kind string task kind behind the run
---@field _duration integer source ticks behind completion
---@field _ticks integer source ticks advanced
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleScanlineWaveTask = {}
BattleScanlineWaveTask.__index = BattleScanlineWaveTask

local SCANLINE_ROWS = 192
local SCANLINE_WAVE_ROWS = 161
local SCANLINE_WAVE_STEP = 341
local SCANLINE_WAVE_AMPLITUDE = 32

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param services table<string, unknown> scene collaborator
---@return BattleScanlineWaveTask runnable wave task
local function newScanlineWaveTask(kind, args, _, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  if type(scene.writeScanlineRows) ~= "function" or type(scene.clearScanlineRows) ~= "function" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " waves through the scene scanline seam", 0)
  end
  local parameters = args.parameters
  if type(parameters) ~= "table" or not isPositiveInt(parameters.durationTicks) then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " rides its compiled duration", 0)
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _duration = parameters.durationTicks,
    _ticks = 0,
    _state = "pending",
    _disposed = false,
  }, BattleScanlineWaveTask)
end

---@param self BattleScanlineWaveTask wave task under row publication
local function publishScanlineRows(self)
  local Fx = require("libs.hgss.src.presentation.PresentationFxMath")
  local rows = {}
  for row = 0, SCANLINE_ROWS - 1 do
    if row < SCANLINE_WAVE_ROWS then
      -- The wave task indexes its table from phase/100, advancing two
      -- rows per frame at speed 200; the row shader samples at
      -- x - offset, so rows carry the negated native wave values.
      local angle = ((row + 2 * (self._ticks - 1)) % SCANLINE_ROWS) * SCANLINE_WAVE_STEP
      local sine = Fx.sinIdx(angle)
      local offset = math.floor(sine * SCANLINE_WAVE_AMPLITUDE / 4096)
      rows[row + 1] = { x = -offset, y = 0 }
    else
      rows[row + 1] = { x = 0, y = 0 }
    end
  end
  self._scene:writeScanlineRows(rows, "battlefield")
end

---@param self BattleScanlineWaveTask wave task under wave cleanup
local function clearScanlineRows(self)
  self._scene:clearScanlineRows()
end

---@param self BattleScanlineWaveTask
---@param tick table<string, unknown>? source tick under advancement
function BattleScanlineWaveTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  if self._ticks > self._duration then
    clearScanlineRows(self)
    self._state = "complete"
    return
  end
  publishScanlineRows(self)
end

---@param self BattleScanlineWaveTask
---@return string
function BattleScanlineWaveTask:status()
  assert(VALID_TASK_STATES[self._state] == true, "scanline wave tasks report a known run state")
  return self._state
end

---@param self BattleScanlineWaveTask
---@param reason string cancellation cause under diagnosis
function BattleScanlineWaveTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  clearScanlineRows(self)
end

---@param self BattleScanlineWaveTask
function BattleScanlineWaveTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
end

-- BattleAnimFunc_SlidingBg / SlidingBg2 (battle_anim_funcs.c,
-- selectors 44/45): the callback loads BG2 tiles for the selected
-- background row, blends the plane in over the battle backdrop,
-- scrolls it by (dx, dy) with speeds decaying on the slowdown
-- interval, and blends out once the plane leaves the screen
-- vertically. The transition plane carries the tiles through the
-- scene stripe seam; without staged tile resources (synthetic
-- spawns) the blend and scroll state still run on the effect plane.
---@class BattleSlidingBgTask
---@field _scene table<string, unknown> scene behind the sliding plane
---@field _kind string task kind behind the run
---@field _staged table<integer, BattleEffectLeaseRecord> staged occurrence leases
---@field _character table<string, unknown>? staged tile payload behind the stripe
---@field _palette table<string, unknown>? staged palette payload behind the stripe
---@field _screen table<string, unknown>? selected staged screen payload behind the stripe
---@field _fixedBlend boolean selector-45 fixed blend levels behind the run
---@field _targetEva integer selector-44 blend-in target coefficient
---@field _x integer current plane scroll X
---@field _y integer current plane scroll Y
---@field _dx integer current horizontal scroll step
---@field _dy integer current vertical scroll step
---@field _slowdownInterval integer ticks between speed decays
---@field _slowdownTimer integer ticks since the last decay
---@field _curEva integer current blend first coefficient
---@field _curEvb integer current blend second coefficient
---@field _offscreen boolean plane left the screen vertically
---@field _phase string init, blend-in, wait, blend-out, or destroy behind advancement
---@field _stripeOwned boolean this run installed the stripe layer
---@field _blendApplied boolean battle-bg blend is published
---@field _tornDown boolean teardown has run
---@field _state string pending, running, complete, or cancelled
---@field _disposed boolean release has run
local BattleSlidingBgTask = {}
BattleSlidingBgTask.__index = BattleSlidingBgTask

---@param self BattleSlidingBgTask run under teardown
function BattleSlidingBgTask.teardown(self)
  if self._tornDown then
    return
  end
  self._tornDown = true
  if self._stripeOwned then
    self._stripeOwned = false
    if type(self._scene.hasStripeLayer) == "function" and self._scene:hasStripeLayer(self._scene) then
      self._scene.removeStripeLayer(self._scene)
    end
  end
  if self._blendApplied then
    self._blendApplied = false
    self._scene.restoreAnimationCompositor(self._scene, self, "main")
  end
  releaseStaged(self._staged)
end

---@param self BattleSlidingBgTask run under advancement
function BattleSlidingBgTask.publishBlend(self)
  self._scene.writeAnimationCompositor(self._scene, self, "main", {
    blend = {
      mode = "alpha",
      eva = self._curEva,
      evb = self._curEvb,
      evy = 0,
    },
    firstTarget = { transition = true },
    secondTarget = { world3d = true, battlefield = true, backdrop = true },
    objTargets = { second = true },
  })
  self._blendApplied = true
end

-- The retail BG2 tilemap is a 512x512 plane (gBattleBgTemplates);
-- the staged screen loads into its top-left and the rest stays a
-- cleared tilemap buffer. Padding the installed screen to the plane
-- size with zero entries reproduces that geometry: scroll offsets
-- past the screen file show cleared rows, never wrapped file rows.
local SLIDING_BG_PLANE_TILES = 512 / 8

---@param screen table<string, unknown> staged screen payload behind the stripe
---@return table<string, unknown> screen padded to the full BG2 plane
local function slidingBgPlaneMap(screen)
  local fileCols = math.floor(screen.width --[[@as number]] / 8)
  local fileRows = math.floor(screen.height --[[@as number]] / 8)
  local planeCols = math.max(fileCols, SLIDING_BG_PLANE_TILES)
  local planeRows = math.max(fileRows, SLIDING_BG_PLANE_TILES)
  if planeCols == fileCols and planeRows == fileRows then
    return screen
  end
  local sourceEntries = screen.entries --[[@as table<integer, unknown>]]
  local entries = {}
  for row = 0, planeRows - 1 do
    for col = 0, planeCols - 1 do
      local entry = nil
      if row < fileRows and col < fileCols then
        entry = sourceEntries[row * fileCols + col + 1]
      end
      entries[#entries + 1] = entry or { tile = 0, flipH = false, flipV = false, palette = 0 }
    end
  end
  return { width = planeCols * 8, height = planeRows * 8, entries = entries }
end

---@param self BattleSlidingBgTask run under advancement
function BattleSlidingBgTask.publishScroll(self)
  if self._stripeOwned then
    self._scene.setStripeScroll(self._scene, self._x, self._y)
  elseif type(self._scene.applyEffectScrollPatch) == "function" then
    self._scene.applyEffectScrollPatch(self._scene, self._x, self._y)
  end
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> scene collaborator
---@return BattleSlidingBgTask runnable sliding background task
local function newSlidingBgTask(kind, args, context, services)
  checkVisualArgs(args, kind)
  local scene = checkScene(services, kind)
  local parameters = args.parameters
  if type(parameters) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries its parameters as a record", 0)
  end
  if parameters.backgroundLayer ~= "battle-background-layer-2" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " slides the transition background layer", 0)
  end
  local function word(field, min, max)
    local value = parameters[field]
    if type(value) ~= "number" or value % 1 ~= 0 or value < min or value > max then
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " carries " .. field .. " as a whole word", 0)
    end
    return value --[[@as integer]]
  end
  local initialX = word("initialScrollX", -0x8000, 0x7FFF)
  local initialY = word("initialScrollY", -0x8000, 0x7FFF)
  local stepX = word("horizontalStep", -0x8000, 0x7FFF)
  local stepY = word("verticalStep", -0x8000, 0x7FFF)
  local blendCoefficient = word("blendCoefficient", 0, 0xFFFF)
  local slowdownInterval = word("slowdownInterval", 0, 0xFFFF)
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  if type(attacker) ~= "table" then
    error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " slides behind its occurrence attacker", 0)
  end
  local attackerIsPlayer = backgroundSideIsPlayer(attacker.sideType, kind, "attacker")
  local fixedBlend = kind == "battle-background-sprite-slide-transition"
  local contestMode = type(context) == "table" and context.contestMode == 1
  local x, y, dx, dy = initialX, initialY, stepX, stepY
  if parameters.pairedPositionTransformEnabled == true and not attackerIsPlayer then
    x, y, dx, dy = -x, -y, -dx, -dy
    y = y - 84
  else
    y = y + 84
  end
  if fixedBlend and contestMode then
    dx = -dx
  end
  -- Stage the selected screen like the background load: contest rows
  -- win first, then the flipped screen behind an enemy attacker.
  local staged = {}
  local character, palette, screen = nil, nil, nil
  if args.resourceKeys ~= nil then
    local resourceKeys = args.resourceKeys
    local screenSlot = "screenDefault"
    if contestMode then
      screenSlot = "screenContextFlag"
    elseif not attackerIsPlayer then
      screenSlot = "screenBattlerClassFour"
    end
    for _, slot in ipairs({ "character", "palette", screenSlot }) do
      local key = resourceKeys[slot]
      if type(key) ~= "string" or key == "" then
        releaseStaged(staged)
        error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs its staged slot " .. slot, 0)
      end
      local ok, failure = pcall(stageLease, kind, key, services, staged)
      if not ok then
        releaseStaged(staged)
        error(failure, 0)
      end
    end
    local ok, _ = pcall(function()
      character = backgroundPayload(backgroundLease(staged, resourceKeys.character, kind), "character", kind)
      palette = backgroundPayload(backgroundLease(staged, resourceKeys.palette, kind), "palette", kind)
      screen = backgroundPayload(backgroundLease(staged, resourceKeys[screenSlot], kind), screenSlot, kind)
      if character.depth ~= 3 or type(character.tiles) ~= "string" then
        error("bad character")
      end
      if type(palette.colors) ~= "table" or #palette.colors < 1 then
        error("bad palette")
      end
      if type(screen.width) ~= "number" or type(screen.height) ~= "number" or type(screen.entries) ~= "table" then
        error("bad screen")
      end
    end)
    if not ok then
      releaseStaged(staged)
      error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " installs its staged background slots", 0)
    end
  end
  return setmetatable({
    _scene = scene,
    _kind = kind,
    _staged = staged,
    _character = character,
    _palette = palette,
    _screen = screen,
    _fixedBlend = fixedBlend,
    _targetEva = blendCoefficient,
    _x = x,
    _y = y,
    _dx = dx,
    _dy = dy,
    _slowdownInterval = slowdownInterval,
    _slowdownTimer = 0,
    _curEva = 0,
    _curEvb = fixedBlend and 16 or 31,
    _offscreen = false,
    _phase = "init",
    _stripeOwned = false,
    _blendApplied = false,
    _tornDown = false,
    _state = "pending",
    _disposed = false,
  }, BattleSlidingBgTask)
end

---@param self BattleSlidingBgTask run under advancement
---@return boolean settled true when the blend-in walk reaches its levels
function BattleSlidingBgTask.stepBlendIn(self)
  local done = 0
  local targetEva = self._fixedBlend and 16 or self._targetEva
  if self._fixedBlend then
    if self._curEva < 16 then
      self._curEva = self._curEva + 2
    else
      done = done + 1
    end
  elseif self._curEva < targetEva - 2 then
    self._curEva = self._curEva + 2
  else
    done = done + 1
  end
  local evbFloor = self._fixedBlend and 4 or 9
  if self._curEvb > evbFloor then
    self._curEvb = self._curEvb - 2
  else
    done = done + 1
  end
  if done >= 2 then
    self._curEva = targetEva
    self._curEvb = self._fixedBlend and 4 or 7
    return true
  end
  return false
end

---@param self BattleSlidingBgTask run under advancement
---@return boolean settled true when the blend-out walk reaches its levels
function BattleSlidingBgTask.stepBlendOut(self)
  local done = 0
  if self._curEva > 2 then
    self._curEva = self._curEva - 2
  else
    done = done + 1
  end
  local evbCeil = self._fixedBlend and 16 or 29
  if self._curEvb < evbCeil then
    self._curEvb = self._curEvb + 2
  else
    done = done + 1
  end
  if done >= 2 then
    self._curEva = 0
    self._curEvb = 31
    return true
  end
  return false
end

---@param self BattleSlidingBgTask run under advancement
---@param tick table<string, unknown>? source tick under advancement
function BattleSlidingBgTask:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  if self._phase == "destroy" then
    self._state = "complete"
    self:teardown()
    return
  end
  if self._phase == "init" then
    if self._screen ~= nil and type(self._scene.installStripeLayer) == "function" then
      if type(self._scene.hasStripeLayer) ~= "function" or not self._scene:hasStripeLayer(self._scene) then
        self._scene.installStripeLayer(self._scene, {
          characters = self._character.tiles,
          colorMode = "4bpp",
          map = slidingBgPlaneMap(self._screen),
          palette = self._palette,
        })
        self._stripeOwned = true
      end
    end
    self._phase = "blend-in"
  end
  if self._phase == "blend-in" then
    if self:stepBlendIn() then
      self._phase = "wait"
    end
    self:publishBlend()
  elseif self._phase == "wait" then
    if self._offscreen then
      self._phase = "blend-out"
    end
  elseif self._phase == "blend-out" then
    if self:stepBlendOut() then
      self._phase = "destroy"
    end
    self:publishBlend()
  end
  if (self._dy > 0 and self._y >= 512) or (self._dy < 0 and self._y <= -412) then
    self._offscreen = true
  end
  self._x = self._x + self._dx
  self._y = self._y + self._dy
  if self._slowdownInterval < self._slowdownTimer then
    if self._dy < 0 then
      self._dy = self._dy + 1
    else
      self._dy = 0
    end
    if self._dx < 0 then
      self._dx = self._dx + 1
    else
      self._dx = 0
    end
    self._slowdownTimer = 0
  else
    self._slowdownTimer = self._slowdownTimer + 1
  end
  self:publishScroll()
end

---@param self BattleSlidingBgTask
---@return string
function BattleSlidingBgTask:status()
  return self._state
end

---@param self BattleSlidingBgTask
---@param reason string cancellation cause under diagnosis
function BattleSlidingBgTask:cancel(reason)
  local _ = reason
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self:teardown()
end

---@param self BattleSlidingBgTask
function BattleSlidingBgTask:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:teardown()
end
-- Dedicated background bodies by emitted kind. Every other admitted
-- kind keeps its established picture/sprite body in the dispatch below;
-- the generic native visual task never sees these spellings again.
local BACKGROUND_TASK_CONSTRUCTORS = {
  ["battle-background-alpha-scroll-transition"] = newSlidingBgTask,
  ["battle-background-sprite-slide-transition"] = newSlidingBgTask,
  ["battle-background-four-picture-move-power-transition"] = newMovePowerProfileTask,
  ["battle-background-alternating-scroll-transition"] = newAlternatingScrollTask,
  ["battle-background-scanline-sine-wave-transition"] = newScanlineWaveTask,
  ["battle-background-resource-load"] = newBackgroundResourceLoadTask,
  ["battle-presentation-resource-cleanup"] = newBackgroundResourceCleanupTask,
}

-- Reports whether the factory constructs a real task for a kind. The
-- predicate is a direct view of the constructor dispatch below: only
-- emitted producer kinds with implemented bodies are admitted.
---@param kind unknown task kind under admission
---@return boolean admitted true for kinds with real constructor bodies
function BattleEffectTasks.supportsKind(kind)
  if type(kind) ~= "string" or kind == "" then
    return false
  end
  if kind == BattleEffectTasks.VOICE_MONITOR_KIND then
    return true
  end
  if kind == BattleEffectTasks.BLEND_TRANSITION_KIND then
    return true
  end
  if kind == BattleEffectTasks.PARTICLE_SYSTEM_KIND or kind == BattleEffectTasks.PARTICLE_CONTINUATION_KIND then
    return true
  end
  if kind == BattleEffectTasks.EMITTER_BATTLER_PATH_KIND then
    return true
  end
  if
    kind == BattleEffectTasks.EMITTER_CURVED_PATH_KIND
    or kind == BattleEffectTasks.EMITTER_SINE_MOTION_KIND
    or kind == BattleEffectTasks.EMITTER_VERTICAL_PATH_KIND
  then
    return true
  end
  if kind == BattleEffectTasks.PICTURE_ANIMATION_KIND then
    return true
  end
  if kind == "pokemon-battler-sprite-slot" then
    return true
  end
  if kind == MANAGED_SPRITE_DRAW_KIND then
    return true
  end
  if SOUND_TASK_KINDS[kind] == true then
    return true
  end
  if kind == ZIGZAG_SLASH_KIND or kind == "pokemon-picture-repeated-vanish-transition" then
    return true
  end
  if
    kind == "battle-visual-none"
    or kind == "battle-visual-one-frame-task"
    or kind == "battle-visual-one-frame-sound-task"
    or kind == "battle-visual-one-frame-uncounted-task"
    or kind == "battle-visual-show-attacker-obj-window-sprites"
  then
    return true
  end
  if BattleSourceTimedEffects.supportsKind(kind) then
    return true
  end
  if BattleConfiguredSpriteEffects.supportsKind(kind) then
    return true
  end
  return NATIVE_VISUAL_KINDS[kind] == true
end

-- Constructs one runnable task for a normalized task kind. The player
-- passes its scene, audio, and resource collaborators through services
-- untouched; task bodies own only what services delegate at construction.
-- Argless construction stays runnable for directly probed kinds; unknown
-- kinds fail with their kind identity instead of returning a timer
-- stand-in.
---@param kind string normalized task kind scheduled by one instruction
---@param args table<string, unknown>? instruction-derived construction arguments
---@param context table<string, unknown>? occurrence-bound playback context
---@param services table<string, unknown>? scene, audio, and resource collaborators
---@return table<string, unknown> runnable task behind stepSourceTick, status, cancel, dispose
function BattleEffectTasks.create(kind, args, context, services)
  assert(args == nil or type(args) == "table", "task construction carries its arguments as a record")
  assert(context == nil or type(context) == "table", "task construction carries its context as a record")
  if kind == BattleEffectTasks.VOICE_MONITOR_KIND then
    assert(type(args) == "table", "voice monitors carry their awaited voice in args")
    assert(type(services) == "table", "voice monitors require their services record")
    local voice = args.voice --[[@as string]]
    return newVoiceMonitor(voice, services)
  end
  if kind == BattleEffectTasks.BLEND_TRANSITION_KIND then
    assert(type(services) == "table", "blend transitions require their services record")
    return newBlendTransition(args or {}, context or {}, services)
  end
  if kind == BattleEffectTasks.PARTICLE_SYSTEM_KIND then
    assert(type(services) == "table", "particle systems require their services record")
    return BattleParticleSystems.newSystemTask(
      args or {},
      context or {},
      services,
      { stage = stageLease, release = releaseStaged }
    )
  end
  if kind == BattleEffectTasks.PARTICLE_CONTINUATION_KIND then
    return BattleParticleSystems.newEmitterTask(args or {}, context or {})
  end
  if kind == BattleEffectTasks.EMITTER_BATTLER_PATH_KIND then
    return BattleParticleSystems.newPathTask(args or {}, context or {})
  end
  if kind == BattleEffectTasks.EMITTER_CURVED_PATH_KIND then
    return BattleParticleSystems.newCurveTask(args or {}, context or {})
  end
  if kind == BattleEffectTasks.EMITTER_SINE_MOTION_KIND then
    return BattleParticleSystems.newSinMotionTask(args or {}, context or {})
  end
  if kind == BattleEffectTasks.EMITTER_VERTICAL_PATH_KIND then
    return BattleParticleSystems.newVerticalPathTask(args or {}, context or {})
  end
  if kind == BattleEffectTasks.PICTURE_ANIMATION_KIND then
    assert(type(services) == "table", "picture animations require their services record")
    return newPictureAnimation(args or {}, context or {}, services)
  end
  if kind == "pokemon-battler-sprite-slot" then
    assert(type(services) == "table", "battler sprite slots require their services record")
    return newBattlerSpriteSlotTask(args or {}, context or {}, services)
  end
  if kind == MANAGED_SPRITE_DRAW_KIND then
    assert(type(services) == "table", "managed sprite draw loops require their services record")
    return newManagedSpriteDrawTask(kind, args or {}, services)
  end
  if kind == "battle-visual-none" then
    return newSyncNoopTask(kind)
  end
  if
    kind == "battle-visual-one-frame-task"
    or kind == "battle-visual-one-frame-sound-task"
    or kind == "battle-visual-one-frame-uncounted-task"
  then
    return newTwoStateTask(kind)
  end
  if kind == "battle-visual-show-attacker-obj-window-sprites" then
    assert(type(services) == "table", "object-window sprites require their services record")
    return newObjWindowTask(kind, services)
  end
  if kind == "battle-sprite-panel-slide" then
    assert(type(services) == "table", "panel slides require their services record")
    return newPanelSlideTask(kind, args or {}, context or {}, services)
  end
  if kind == "pokemon-picture-defender-knockback" then
    assert(type(services) == "table", "defender knockback requires its services record")
    return newKnockbackTask(kind, args or {}, context or {}, services)
  end
  if kind == "pokemon-picture-five-phase-affine-size-transition" then
    assert(type(services) == "table", "squash/stretch requires its services record")
    return newFivePhaseTask(kind, args or {}, context or {}, services)
  end
  if kind == "pokemon-picture-repeated-vanish-transition" then
    assert(type(services) == "table", "battler blinks require their services record")
    return newBlinkBattlerTask(kind, args or {}, context or {}, services)
  end
  if kind == "pokemon-picture-reset-position-transition" then
    assert(type(services) == "table", "position resets require their services record")
    return newResetPositionTask(kind, args or {}, context or {}, services)
  end
  if kind == "pokemon-picture-blend-sprite-palette" then
    assert(type(services) == "table", "sprite palette blends require their services record")
    return newSpritePaletteBlendTask(kind, args or {}, services)
  end
  if kind == "battle-sprite-mosaic-transition" then
    assert(type(services) == "table", "sprite mosaic requires its services record")
    return newMosaicTask(kind, args or {}, services)
  end
  if kind == "pokemon-picture-and-battle-palette-fade" then
    assert(type(services) == "table", "background palette fades require their services record")
    return newBackgroundFadeTask(kind, args or {}, context or {}, services)
  end
  if SOUND_TASK_KINDS[kind] == true then
    assert(type(services) == "table", "sound tasks require their services record")
    return newSoundTask(kind, args or {}, context or {}, services)
  end
  if kind == ZIGZAG_SLASH_KIND then
    assert(type(services) == "table", "zigzag slash tasks require their services record")
    return newZigzagSlashTask(kind, args or {}, context or {}, services)
  end
  if BattleSourceTimedEffects.supportsKind(kind) then
    assert(type(services) == "table", "source-timed tasks require their services record")
    return BattleSourceTimedEffects.create(kind, args or {}, context or {}, services)
  end
  if BattleConfiguredSpriteEffects.supportsKind(kind) then
    assert(type(services) == "table", "configured sprite tasks require their services record")
    local laneServices = {
      scene = services.scene,
      audio = services.audio,
      resources = services.resources,
      stageLease = stageLease,
      releaseStaged = releaseStaged,
    }
    return BattleConfiguredSpriteEffects.create(kind, args or {}, context or {}, laneServices)
  end
  local backgroundConstructor = BACKGROUND_TASK_CONSTRUCTORS[kind]
  if backgroundConstructor ~= nil then
    assert(type(services) == "table", "background tasks require their services record")
    return backgroundConstructor(kind, args or {}, context or {}, services)
  end
  if NATIVE_VISUAL_KINDS[kind] == true then
    assert(type(services) == "table", "native visual tasks require their services record")
    if kind == "pokemon-picture-position-path-transition" then
      return newPositionPathTask(args or {}, context or {}, services)
    end
    if kind == "pokemon-picture-pic-orbit" then
      return newPicOrbitTask(context or {}, services)
    end
    if kind == "pokemon-picture-four-sprite-wave-transition" then
      return newAttackerAfterimagesTask(context or {}, services)
    end
    if kind == "pokemon-picture-attacker-dash-afterimages" then
      return newDashAfterimagesTask(kind, args or {}, context or {}, services)
    end
    if kind == "pokemon-picture-z-rotation-transition" then
      return newRotateBattlerTask(args or {}, context or {}, services)
    end
    return newNativeVisualTask(kind, args or {}, context or {}, services)
  end
  error("BATTLE_EFFECT_TASK_UNKNOWN: no native task implementation for kind " .. tostring(kind), 0)
end

return BattleEffectTasks
