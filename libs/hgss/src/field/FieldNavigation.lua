-- Ephemeral tap-to-walk route state: one request's bounded plans, edge
-- cursor, budgets, and ordinary intent generation. Session-owned; the
-- session arbitrates every intent through its ordinary fixed-tick input
-- path, observes actual commits, and owns all cancellation. The controller
-- never commits movement, never dispatches scripts, never synthesizes held
-- keys, and never restores a request after a modal claim.
--
-- Budgets per request (production): initial search + at most 2 replans
-- (3 searches), 512 expansions per search, 1536 total, 64 executed movement
-- edges, at most 2 seamless boundary continuations, and 32 search expansions
-- per fixed-tick admission call. All deterministic counters, never wall-clock
-- deadlines. A search larger than one slice keeps its heap and progress across
-- ticks and yields no intent until the result settles. A repeated blocker
-- cannot loop: every replan consumes the shared search budget, then the
-- request ends.

local FieldRoutePlanner = require("libs.hgss.src.field.FieldRoutePlanner")

---@class FieldNavigation ephemeral tap-to-walk route state owned by the session
---@field target FieldPickerTarget?
---@field goal FieldRoutePlannerGoal?
---@field goalLive { fieldX: integer, fieldZ: integer }?
---@field finalIntent InteractionIntent? confirmed interaction carried from the winning search state
---@field steps FieldRoutePlannerStep[]?
---@field cursor integer
---@field pending { fieldX: integer, fieldZ: integer, surfaceId: integer? }?
---@field finalFacing string?
---@field allowsAction boolean
---@field terminal { direction: string }?
---@field terminalEmitted boolean
---@field boundaryCrossing string?
---@field boundaryEmitted boolean
---@field warpCrossing { direction: string }? live arrival warp edge after an unreachable tap settles
---@field triggerCrossing { direction: string }? live arrival script-trigger step after a partial walk settles
---@field actionEmitted boolean
---@field arrivalTurnEmitted boolean
---@field planMapId integer?
---@field planSearch FieldRoutePlannerSearch? resumable search awaiting the next tick slice
---@field planGoal FieldRoutePlannerGoal? goal owned by the resumable search
---@field planStart { fieldX: integer, fieldZ: integer, surfaceId: integer?, worldY: number?, mode: string?, mapId: integer? }? live start identity captured when a search starts
---@field inFlight boolean
---@field budgets { searches: integer, expanded: integer, edges: integer, continuations: integer }
---@field limits { maxSearches: integer, maxExpandedPerSearch: integer, maxExpandedTotal: integer, maxEdges: integer, maxContinuations: integer }
local FieldNavigation = {}
FieldNavigation.__index = FieldNavigation

---@class FieldNavigationOptions explicit budgets for fixtures (production defaults otherwise)
---@field maxSearches integer?
---@field maxExpandedPerSearch integer?
---@field maxExpandedTotal integer?
---@field maxEdges integer?
---@field maxContinuations integer?

---@class FieldNavigationQuery live session query context (read-only world views plus production queries)
---@field idle boolean
---@field player { fieldX: integer, fieldZ: integer, surfaceId: integer?, worldY: number?, facing: string }
---@field map FieldRoutePlannerMap
---@field mapId integer?
---@field occupancy (fun(candidate: FieldOccupancyCandidate): string|nil)?
---@field mode string?
---@field isTerminal fun(fieldX: integer, fieldZ: integer): boolean
---@field isIntendedEntry (fun(standX: integer, standZ: integer, facing: string, targetX: integer?, targetZ: integer?): boolean)?
---@field resolveIntent (fun(fieldX: integer, fieldZ: integer, surfaceId: integer?, worldY: number?, facing: string): InteractionIntent?)?
---@field resolveSurface (fun(fieldX: integer, fieldZ: integer, cellKey: string?, sourceSurfaceId: integer?): integer?)?
---@field actorTile fun(actorId: string): FieldPickerActorTile?
---@field standSample (fun(fieldX: integer, fieldZ: integer): { surfaceId: integer, worldY: number }?)? resident terrain sample at a tile center, when available
---@field inputWarp (fun(standX: integer, standZ: integer, facing: string): { mapId: integer?, fieldX: integer, fieldZ: integer, kind: string?, entry: string }?)? live input-path warp identity from a speculative stand, when available
---@field stepWarp (fun(fieldX: integer, fieldZ: integer, facing: string): { mapId: integer?, fieldX: integer, fieldZ: integer, kind: string?, entry: string }?)? live step-path warp identity onto a tile, when available
---@field partnerActorId (fun(): string?)? walking-partner actor identity, when one follows
---@field resolveDirection fun(direction: string): { kind: "step"|"trigger", fieldX: integer, fieldZ: integer, surfaceId: integer? }? actual live input outcome
---@field isLiveIntendedEntry fun(direction: string, targetX: integer?, targetZ: integer?): boolean?
---@field liveWarpTarget (fun(direction: string): { fieldX: integer, fieldZ: integer }?)? live input-path warp from the player stand, when available
---@field isWarpTile (fun(fieldX: integer, fieldZ: integer): boolean)? true when the tile carries a warp event (as opposed to a coordinate script trigger)
---@field isCounterTile (fun(fieldX: integer, fieldZ: integer): boolean?)? true when the tile carries the counter metatile, false when it positively does not, nil when unknown

---@class FieldNavigationAssistance optional touch-selected semantic identity carried with a request
---@field kind "interaction"|"warp" the selected semantic kind, never a new target kind
---@field identity FieldNavigationSelectedIdentity stable selected identity: resolver-confirmed intent fields for interactions, warp record fields for warps
---@field feedback "interaction"|"entrance"|"ordinary" marker feedback the gesture owner draws while the route runs

---@class FieldNavigationSelectedIdentity stable selected semantic identity carried across delayed planning and live admission
---@field kind string? intent or warp kind
---@field mapId integer? resident map identity when both sides carry one
---@field entry string? warp entry flavor for warp identities
---@field fieldX integer? warp tile x for warp identities
---@field fieldZ integer? warp tile z for warp identities
---@field scriptId integer|string? resolver script identity for interaction identities
---@field scriptBankId integer? resolver script bank for interaction identities
---@field targetFieldX integer? resolver target cell for interaction identities
---@field targetFieldZ integer? resolver target cell for interaction identities
---@field targetSurfaceId integer? resolver target surface for interaction identities
---@field targetSourceSurfaceId integer? resolver target source surface for interaction identities
---@field object table<string, unknown>? actor object identity for actor interactions
---@field background table<string, unknown>? background identity, carrying hiddenItem for uncollected hidden items

---@class FieldNavigationClassification read-only semantic classification of one geometry candidate
---@field kind "interaction"|"warp"|"terminal"|"none" classified lane; terminal preserves exact raw taps without assisting
---@field strength "strong"|"moderate"|"weak"? semantic category, never a reachability promise
---@field identity FieldNavigationSelectedIdentity? stable identity for eligible interaction and warp lanes

---@class FieldNavigationIntent one ordinary edge for an admitted idle tick
---@field direction string?
---@field turn string?
---@field action boolean?

FieldNavigation.MAX_SEARCHES = 3
FieldNavigation.MAX_EXPANDED_PER_SEARCH = 512
FieldNavigation.MAX_EXPANDED_TOTAL = 1536
FieldNavigation.MAX_EXPANDED_PER_TICK = 32
FieldNavigation.MAX_EDGES = 64
FieldNavigation.MAX_CONTINUATIONS = 2

-- Approach enumeration order: fixed so repeated plans agree. Each entry is
-- the stand cell offset from the target plus the facing toward the target.
local APPROACHES = {
  { dx = 0, dz = -1, facing = "south" },
  { dx = 0, dz = 1, facing = "north" },
  { dx = -1, dz = 0, facing = "east" },
  { dx = 1, dz = 0, facing = "west" },
}

---@param options FieldNavigationOptions?
---@return FieldNavigation
function FieldNavigation.new(options)
  options = options or {}
  return setmetatable({
    target = nil,
    failed = false,
    partial = false,
    goal = nil,
    goalLive = nil,
    finalIntent = nil,
    steps = nil,
    cursor = 1,
    pending = nil,
    finalFacing = nil,
    allowsAction = false,
    terminal = nil,
    terminalEmitted = false,
    boundaryCrossing = nil,
    boundaryEmitted = false,
    warpCrossing = nil,
    actionEmitted = false,
    arrivalTurnEmitted = false,
    planMapId = nil,
    planSearch = nil,
    planGoal = nil,
    planStart = nil,
    inFlight = false,
    budgets = { searches = 0, expanded = 0, edges = 0, continuations = 0 },
    limits = {
      maxSearches = options.maxSearches or FieldNavigation.MAX_SEARCHES,
      maxExpandedPerSearch = options.maxExpandedPerSearch or FieldNavigation.MAX_EXPANDED_PER_SEARCH,
      maxExpandedTotal = options.maxExpandedTotal or FieldNavigation.MAX_EXPANDED_TOTAL,
      maxEdges = options.maxEdges or FieldNavigation.MAX_EDGES,
      maxContinuations = options.maxContinuations or FieldNavigation.MAX_CONTINUATIONS,
    },
  }, FieldNavigation)
end

function FieldNavigation:_resetRoute()
  self.goal = nil
  self.goalLive = nil
  self.finalIntent = nil
  self.steps = nil
  self.cursor = 1
  self.pending = nil
  self.finalFacing = nil
  self.allowsAction = false
  self.terminal = nil
  self.terminalEmitted = false
  self.boundaryCrossing = nil
  self.boundaryEmitted = false
  self.warpCrossing = nil
  self.triggerCrossing = nil
  self.actionEmitted = false
  self.arrivalTurnEmitted = false
  self.planSearch = nil
  self.planGoal = nil
  self.planStart = nil
  self.inFlight = false
  self.partial = false
end

-- Requests navigation to a stable picker target. Replaces any pending
-- future route; ordinary motion already committed is untouched. Returns
-- false for a malformed target instead of planning garbage.
---@param target FieldPickerTarget stable picker target
---@return boolean
function FieldNavigation:request(target)
  if type(target) ~= "table" then
    return false
  end
  if target.kind ~= "tile" and target.kind ~= "actor" and target.kind ~= "uncovered" then
    return false
  end
  if type(target.fieldX) ~= "number" or target.fieldX % 1 ~= 0 then
    return false
  end
  if type(target.fieldZ) ~= "number" or target.fieldZ % 1 ~= 0 then
    return false
  end
  if target.kind == "actor" and type(target.actorId) ~= "string" then
    return false
  end
  -- An optional touch-selected semantic identity rides the copied target;
  -- malformed descriptors fall back to the exact request. The marker copy
  -- carries the feedback tag so the gesture owner can draw the accepted
  -- route distinctly without a separate channel.
  local assistance = nil
  if type(target.assistance) == "table" then
    local descriptor = target.assistance
    if
      (descriptor.kind == "interaction" or descriptor.kind == "warp")
      and type(descriptor.identity) == "table"
      and (
        descriptor.feedback == "interaction"
        or descriptor.feedback == "entrance"
        or descriptor.feedback == "ordinary"
      )
    then
      local identityCopy = {}
      for key, value in pairs(descriptor.identity) do
        identityCopy[key] = value
      end
      assistance = { kind = descriptor.kind, identity = identityCopy, feedback = descriptor.feedback }
    end
  end
  local marker = target.marker
  if assistance ~= nil and type(marker) == "table" then
    local stamped = {}
    for key, value in pairs(marker) do
      stamped[key] = value
    end
    stamped.feedback = assistance.feedback
    marker = stamped
  end
  self:cancel()
  self.failed = false
  self.target = {
    kind = target.kind,
    fieldX = target.fieldX,
    fieldZ = target.fieldZ,
    surfaceId = target.surfaceId,
    worldY = target.worldY,
    cellKey = target.cellKey,
    sourceSurfaceId = target.sourceSurfaceId,
    actorId = target.actorId,
    marker = marker,
    assistance = assistance,
  }
  return true
end

function FieldNavigation:cancel()
  self:_resetRoute()
  self.target = nil
  self.failed = false
  self.planMapId = nil
  self.budgets = { searches = 0, expanded = 0, edges = 0, continuations = 0 }
end

-- Reports one request that ended without a route.
---@return boolean failed
function FieldNavigation:takeFailure()
  local failed = self.failed
  self.failed = false
  return failed
end

function FieldNavigation:_fail()
  self:_resetRoute()
  self.target = nil
  self.planMapId = nil
  self.failed = true
end

---@return boolean
function FieldNavigation:isActive()
  return self.target ~= nil
end

-- The neutral destination marker triple while the request is active, or nil
-- once it ends. The owner reprojects it onto the eligible frame and hides
-- it when unpresentable.
---@return FieldPickerMarker?
function FieldNavigation:markerTarget()
  if self.target == nil then
    return nil
  end
  return self.target.marker
end

---@return { searches: integer, expanded: integer, edges: integer, continuations: integer } budget counters for tests and diagnostics
function FieldNavigation:budgetSnapshot()
  return {
    searches = self.budgets.searches,
    expanded = self.budgets.expanded,
    edges = self.budgets.edges,
    continuations = self.budgets.continuations,
  }
end

local function approachCells(targetX, targetZ)
  local cells = {}
  for _, approach in ipairs(APPROACHES) do
    cells[#cells + 1] = {
      fieldX = targetX + approach.dx,
      fieldZ = targetZ + approach.dz,
      facing = approach.facing,
    }
  end
  return cells
end

local function actorApproachCells(targetX, targetZ)
  local cells = approachCells(targetX, targetZ)
  for _, approach in ipairs(APPROACHES) do
    cells[#cells + 1] = {
      fieldX = targetX + approach.dx * 2,
      fieldZ = targetZ + approach.dz * 2,
      facing = approach.facing,
    }
  end
  return cells
end

local function sameInteractionIdentity(first, second)
  if
    first == nil
    or second == nil
    or first.kind ~= second.kind
    or first.mapId ~= second.mapId
    or first.scriptBankId ~= second.scriptBankId
    or first.scriptId ~= second.scriptId
  then
    return false
  end
  if first.object ~= nil or second.object ~= nil then
    -- Actor identity is the stable object/event/sprite triple, never the
    -- captured tile coordinates: a walking NPC keeps its identity while
    -- its tile changes between classification and planning.
    return first.object ~= nil
      and second.object ~= nil
      and first.object.actorId == second.object.actorId
      and first.object.objectEventId == second.object.objectEventId
      and first.object.spriteId == second.object.spriteId
  end
  if
    first.targetFieldX ~= second.targetFieldX
    or first.targetFieldZ ~= second.targetFieldZ
    or first.targetSurfaceId ~= second.targetSurfaceId
    or first.targetSourceSurfaceId ~= second.targetSourceSurfaceId
  then
    return false
  end
  if first.background ~= nil or second.background ~= nil then
    local firstBackground, secondBackground = first.background, second.background
    if firstBackground == nil or secondBackground == nil then
      return false
    end
    local firstHidden, secondHidden = firstBackground.hiddenItem, secondBackground.hiddenItem
    return firstBackground.eventIndex == secondBackground.eventIndex
      and firstBackground.type == secondBackground.type
      and firstBackground.direction == secondBackground.direction
      and (firstHidden and firstHidden.flagId or nil) == (secondHidden and secondHidden.flagId or nil)
      and (firstHidden and firstHidden.itemId or nil) == (secondHidden and secondHidden.itemId or nil)
      and (firstHidden and firstHidden.quantity or nil) == (secondHidden and secondHidden.quantity or nil)
  end
  return true
end

local CLASSIFY_FACINGS = { "north", "south", "east", "west" }

-- Whether a resolver intent selects exactly the classified tile: same
-- target cell, and same surface when both sides carry one.
---@param intent InteractionIntent? production resolver intent
---@param target FieldPickerTarget stable geometry target
---@return boolean
local function tileIntentMatches(intent, target)
  if type(intent) ~= "table" then
    return false
  end
  if intent.kind ~= "object" and intent.kind ~= "background" and intent.kind ~= "standard" then
    return false
  end
  if intent.targetFieldX ~= target.fieldX or intent.targetFieldZ ~= target.fieldZ then
    return false
  end
  if target.surfaceId ~= nil and intent.targetSurfaceId ~= nil and intent.targetSurfaceId ~= target.surfaceId then
    return false
  end
  return true
end

-- Strength follows the semantic category the resolver confirmed: visible
-- actors, items, signs, and the Center PC are strong; field-move obstacles,
-- door and stair warps, and uncollected hidden items are moderate; the
-- walking partner is weak when it resolves at all. Nil when the intent
-- carries no eligible identity.
-- Retail background kinds (global_fieldmap.h): 0 is an ordinary event,
-- 1 is a signpost, 2 is a hidden item. Collected hidden items never reach
-- classification; the uncollected branch below already returned.
local BG_TYPE_SIGNPOST = 1

---@param intent InteractionIntent? production resolver intent selecting the target
---@param partnerId string? walking-partner actor identity, when one follows
---@return "strong"|"moderate"|"weak"?
local function strengthForIntent(intent, partnerId)
  if type(intent) ~= "table" then
    return nil
  end
  if intent.kind == "object" then
    if type(intent.object) ~= "table" or type(intent.object.actorId) ~= "string" then
      return nil
    end
    if partnerId ~= nil and intent.object.actorId == partnerId then
      return "weak"
    end
    return "strong"
  end
  if intent.kind == "background" then
    if type(intent.background) ~= "table" then
      return nil
    end
    if intent.background.hiddenItem ~= nil then
      return "moderate"
    end
    -- Only recognized visible background affordances earn assistance:
    -- signposts are the visible family, while ordinary events and
    -- unrecognized invisible script backgrounds receive none as nearby
    -- candidates (an exact tap on them is still protected separately).
    if intent.background.type == BG_TYPE_SIGNPOST then
      return "strong"
    end
    return nil
  end
  -- Standard metatile scripts are field-move obstacles, except the Center
  -- PC, which the resolver reports under its long-standing script name.
  -- Only those known visible affordances earn assistance.
  if intent.scriptId == "common.pokecenter_pc" then
    return "strong"
  end
  if
    intent.scriptId == "common.field_headbutt"
    or intent.scriptId == "common.field_rock_climb"
    or intent.scriptId == "common.field_surf"
    or intent.scriptId == "common.field_waterfall"
    or intent.scriptId == "common.field_whirlpool"
  then
    return "moderate"
  end
  return nil
end

-- Classifies one actor candidate: the resolver must confirm an ordinary
-- Action against the actor's live tile from an adjacent or counter
-- approach. Nil identity, a despawned actor, or no confirming approach
-- reads as no candidacy.
---@param query FieldNavigationQuery live session query context
---@param target FieldPickerTarget stable actor target
---@param partnerId string? walking-partner actor identity, when one follows
---@return FieldNavigationClassification
local function classifyActorTarget(query, target, partnerId)
  local actorTile = query.actorTile
  local resolveIntent = query.resolveIntent
  local standSample = query.standSample
  if type(actorTile) ~= "function" or type(resolveIntent) ~= "function" or type(standSample) ~= "function" then
    return { kind = "none" }
  end
  local live = actorTile(target.actorId)
  if type(live) ~= "table" or type(live.fieldX) ~= "number" or type(live.fieldZ) ~= "number" then
    return { kind = "none" }
  end
  for _, approach in ipairs(actorApproachCells(live.fieldX, live.fieldZ)) do
    local sample = standSample(approach.fieldX, approach.fieldZ)
    if sample ~= nil then
      local intent = resolveIntent(approach.fieldX, approach.fieldZ, sample.surfaceId, sample.worldY, approach.facing)
      if
        type(intent) == "table"
        and intent.kind == "object"
        and type(intent.object) == "table"
        and intent.object.actorId == target.actorId
      then
        local strength = "strong"
        if partnerId ~= nil and target.actorId == partnerId then
          strength = "weak"
        end
        return { kind = "interaction", strength = strength, identity = intent }
      end
    end
  end
  return { kind = "none" }
end

-- Classifies one tile candidate: a live input or step warp into the tile
-- first, then a resolver-confirmed facing interaction on the exact tile,
-- then terminal preservation for exact raw taps. Two distinct eligible
-- interaction identities from different approaches decline the candidate
-- rather than guessing between them.
---@param query FieldNavigationQuery live session query context
---@param target FieldPickerTarget stable tile target
---@param partnerId string? walking-partner actor identity, when one follows
---@return FieldNavigationClassification
local function classifyTileTarget(query, target, partnerId)
  local inputWarp = query.inputWarp
  if type(inputWarp) == "function" then
    for _, approach in ipairs(approachCells(target.fieldX, target.fieldZ)) do
      local warp = inputWarp(approach.fieldX, approach.fieldZ, approach.facing)
      if warp ~= nil and warp.fieldX == target.fieldX and warp.fieldZ == target.fieldZ then
        return { kind = "warp", strength = "moderate", identity = warp }
      end
    end
    for _, facing in ipairs(CLASSIFY_FACINGS) do
      local warp = inputWarp(target.fieldX, target.fieldZ, facing)
      if warp ~= nil and warp.fieldX == target.fieldX and warp.fieldZ == target.fieldZ then
        return { kind = "warp", strength = "moderate", identity = warp }
      end
    end
  end
  local stepWarp = query.stepWarp
  if type(stepWarp) == "function" then
    for _, facing in ipairs(CLASSIFY_FACINGS) do
      local warp = stepWarp(target.fieldX, target.fieldZ, facing)
      if warp ~= nil and warp.fieldX == target.fieldX and warp.fieldZ == target.fieldZ then
        return { kind = "warp", strength = "moderate", identity = warp }
      end
    end
  end
  local resolveIntent = query.resolveIntent
  local standSample = query.standSample
  if type(resolveIntent) == "function" and type(standSample) == "function" then
    local first = nil
    local firstMatch = nil
    local conflicted = false
    for _, approach in ipairs(approachCells(target.fieldX, target.fieldZ)) do
      local sample = standSample(approach.fieldX, approach.fieldZ)
      if sample ~= nil then
        local intent = resolveIntent(approach.fieldX, approach.fieldZ, sample.surfaceId, sample.worldY, approach.facing)
        if tileIntentMatches(intent, target) then
          if firstMatch == nil then
            firstMatch = intent
          elseif not sameInteractionIdentity(firstMatch, intent) then
            conflicted = true
          end
          local strength = strengthForIntent(intent, partnerId)
          if strength ~= nil then
            if first == nil then
              first = { kind = "interaction", strength = strength, identity = intent }
            elseif not sameInteractionIdentity(first.identity, intent) then
              conflicted = true
              break
            end
          end
        end
      end
    end
    if not conflicted and first ~= nil then
      return first
    end
    if conflicted or firstMatch ~= nil then
      -- An exact resolver-confirmed interaction (including an ordinary
      -- normal event or an ambiguous approach pair) protects the raw tap
      -- from retargeting, but without a recognized strength it never
      -- qualifies a nearby candidate for attraction.
      return { kind = "interaction", identity = first ~= nil and first.identity or firstMatch }
    end
  end
  if type(query.isTerminal) == "function" and query.isTerminal(target.fieldX, target.fieldZ) == true then
    return { kind = "terminal" }
  end
  return { kind = "none" }
end

-- Read-only semantic classification of one geometry candidate for touch
-- release, through the same approach enumeration and intent matching the
-- planner walks. Never plans a route, never commits, never retains: warp,
-- interaction, terminal (for exact raw preservation), or none. Strength is
-- the semantic category, never a reachability promise.
---@param query FieldNavigationQuery live session query context
---@param target FieldPickerTarget stable geometry target
---@return FieldNavigationClassification
function FieldNavigation.classifyTarget(query, target)
  if type(query) ~= "table" or type(target) ~= "table" then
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
  local partnerId = nil
  if type(query.partnerActorId) == "function" then
    partnerId = query.partnerActorId()
  end
  if target.kind == "actor" then
    if type(target.actorId) ~= "string" then
      return { kind = "none" }
    end
    return classifyActorTarget(query, target, partnerId)
  end
  return classifyTileTarget(query, target, partnerId)
end

-- The touch-selected semantic identity on the active request, or nil for
-- exact requests, which keep every original fallback branch.
---@return FieldNavigationAssistance?
local function activeAssistance(self)
  if self.target == nil then
    return nil
  end
  return self.target.assistance
end

-- A copy of a classification-time interaction identity with the freshly
-- re-resolved composite surface: the stable source identity survives a
-- seamless rebase, the picked composite id does not.
---@param identity FieldNavigationSelectedIdentity resolver-confirmed interaction identity
---@param surfaceId integer? freshly resolved composite surface
---@return FieldNavigationSelectedIdentity rebased copy with the live composite surface
local function rebaseInteractionIdentity(identity, surfaceId)
  local copy = {}
  for key, value in pairs(identity) do
    copy[key] = value
  end
  if surfaceId ~= nil then
    copy.targetSurfaceId = surfaceId
  end
  return copy --[[@as FieldNavigationSelectedIdentity]]
end

-- Whether a live warp record still selects the touch-chosen warp: same
-- tile, and same map when both sides carry one. Maps stay out of the way
-- when a fixture or an older record omits them; an explicit mismatch
-- fails the admission.
---@param warp FieldNavigationSelectedIdentity live warp record
---@param identity FieldNavigationSelectedIdentity selected warp identity
---@param mapId integer? live map identity
---@return boolean
local function warpIdentityMatches(warp, identity, mapId)
  if type(warp) ~= "table" or type(identity) ~= "table" then
    return false
  end
  if warp.fieldX ~= identity.fieldX or warp.fieldZ ~= identity.fieldZ then
    return false
  end
  -- Entry kind is part of the selected identity: an input entry never
  -- admits a step-only warp at the same coordinates, and vice versa.
  if warp.entry ~= nil and identity.entry ~= nil and warp.entry ~= identity.entry then
    return false
  end
  if warp.mapId ~= nil and identity.mapId ~= nil and warp.mapId ~= identity.mapId then
    return false
  end
  if mapId ~= nil and identity.mapId ~= nil and mapId ~= identity.mapId then
    return false
  end
  return true
end

-- Builds the planner goal from the stable target and live state. Actor
-- targets resolve the actor's CURRENT tile every plan (never the visual
-- pick origin); tile targets prefer an intended warp entry, else a walk
-- goal with a resolver-preferred interaction check on the tile itself.
-- Touch-selected identities narrow the goal to the chosen semantic: an
-- assisted interaction only matches its confirmed identity, an assisted
-- warp only enters its selected warp, and anything unmatchable fails
-- instead of falling back to another action or terminal.
---@param query FieldNavigationQuery live session query context
---@return FieldRoutePlannerGoal? goal
function FieldNavigation:_buildGoal(query)
  local target = self.target
  if target == nil then
    return nil
  end
  local assistance = activeAssistance(self)
  if target.kind == "actor" then
    local actorId = assert(target.actorId, "an actor request carries its actor identity")
    local live = query.actorTile(actorId)
    if live == nil or type(live.fieldX) ~= "number" or type(live.fieldZ) ~= "number" then
      return nil
    end
    self.goalLive = { fieldX = live.fieldX, fieldZ = live.fieldZ }
    local match = nil
    if assistance ~= nil then
      if assistance.kind ~= "interaction" then
        return nil
      end
      local reference = assistance.identity
      local function matchSelectedIntent(intent)
        return sameInteractionIdentity(reference, intent)
      end
      match = matchSelectedIntent
    else
      local function matchLiveActorIntent(intent)
        return type(intent) == "table"
          and intent.kind == "object"
          and type(intent.object) == "table"
          and intent.object.actorId == actorId
      end
      match = matchLiveActorIntent
    end
    return {
      kind = "interaction",
      targetX = live.fieldX,
      targetZ = live.fieldZ,
      approaches = actorApproachCells(live.fieldX, live.fieldZ),
      match = match,
    }
  end
  -- Intended warp entries first: a directional entry from an adjacent stand
  -- into the tapped tile consumes the route on the ordinary transition.
  -- A touch-selected warp without a live input entry never falls through
  -- to a plain walk: step-only warps use the exact tile goal below, input
  -- warps without an entry fail.
  local entryApproaches = {}
  if query.isIntendedEntry ~= nil then
    for _, approach in ipairs(APPROACHES) do
      local standX, standZ = target.fieldX + approach.dx, target.fieldZ + approach.dz
      local facing = approach.facing
      if query.isIntendedEntry(standX, standZ, facing, target.fieldX, target.fieldZ) == true then
        entryApproaches[#entryApproaches + 1] = { fieldX = standX, fieldZ = standZ, facing = facing }
      end
    end
    for _, facing in ipairs({ "north", "south", "east", "west" }) do
      if query.isIntendedEntry(target.fieldX, target.fieldZ, facing, target.fieldX, target.fieldZ) == true then
        entryApproaches[#entryApproaches + 1] = { fieldX = target.fieldX, fieldZ = target.fieldZ, facing = facing }
      end
    end
  end
  if #entryApproaches > 0 then
    if assistance ~= nil and assistance.kind ~= "warp" then
      return nil
    end
    if assistance ~= nil and assistance.identity ~= nil and assistance.identity.entry == "step" then
      -- A selected step warp never converts into an input entry when a
      -- live input entry becomes eligible later; it keeps its exact tile
      -- goal below so the step admission owns it.
    else
      self.goalLive = nil
      return {
        kind = "entry",
        targetX = target.fieldX,
        targetZ = target.fieldZ,
        approaches = entryApproaches,
      }
    end
  end
  if assistance ~= nil and assistance.kind == "warp" and assistance.identity.entry ~= "step" then
    return nil
  end
  local surfaceId = target.surfaceId
  if surfaceId ~= nil and query.resolveSurface ~= nil and target.cellKey ~= nil then
    -- Re-resolve the stable source identity after a boundary rebase: the
    -- picked composite surface id belongs to the previous resident region.
    local resolved = query.resolveSurface(target.fieldX, target.fieldZ, target.cellKey, target.sourceSurfaceId)
    if resolved ~= nil then
      surfaceId = resolved
    else
      return nil
    end
  end
  self.goalLive = nil
  -- Whether the tapped tile carries the counter metatile, when the live
  -- map can say: the one-step object extension below is the counter
  -- entry (tap the counter, talk to the guard behind it). An unknown
  -- tile (no behavior query, out of coverage) keeps the legacy
  -- extension so behavior-less fixtures still prove the counter entry.
  local tappedIsCounter = nil
  if type(query.isCounterTile) == "function" then
    local okCounter, isCounter = pcall(query.isCounterTile, target.fieldX, target.fieldZ)
    if okCounter and isCounter ~= nil then
      tappedIsCounter = isCounter == true
    end
  end
  if assistance ~= nil and assistance.kind == "warp" then
    -- Step-only warp: walk the exact tile with no interaction; the live
    -- step admission revalidates the selected warp before the terminal
    -- step, and the session fires it through the ordinary arrival path.
    local stepWarp = query.stepWarp
    if type(stepWarp) ~= "function" then
      return nil
    end
    local selected = false
    for _, facing in ipairs({ "north", "south", "east", "west" }) do
      local warp = stepWarp(target.fieldX, target.fieldZ, facing)
      if
        warp ~= nil
        and warp.fieldX == target.fieldX
        and warp.fieldZ == target.fieldZ
        and warpIdentityMatches(warp, assistance.identity, query.mapId)
      then
        selected = true
        break
      end
    end
    if not selected then
      return nil
    end
    return {
      kind = "tile",
      fieldX = target.fieldX,
      fieldZ = target.fieldZ,
      surfaceId = surfaceId,
      uncoveredOnly = target.kind == "uncovered",
    }
  end
  if assistance ~= nil then
    if assistance.kind ~= "interaction" then
      return nil
    end
    -- Assisted fixed interactions reuse the interaction goal directly:
    -- the planner approaches and fires the selected identity, never a
    -- concluding walk onto the tile.
    local reference = rebaseInteractionIdentity(assistance.identity, surfaceId)
    local function matchSelectedTileIntent(intent)
      return sameInteractionIdentity(reference, intent)
    end
    return {
      kind = "interaction",
      targetX = target.fieldX,
      targetZ = target.fieldZ,
      approaches = actorApproachCells(target.fieldX, target.fieldZ),
      match = matchSelectedTileIntent,
    }
  end
  local interactMatch = nil
  local function matchLiveTileIntent(intent)
    if type(intent) ~= "table" then
      return false
    end
    if intent.targetFieldX == target.fieldX and intent.targetFieldZ == target.fieldZ then
      if surfaceId ~= nil and intent.targetSurfaceId ~= surfaceId then
        return false
      end
      return true
    end
    -- A tapped counter answers with the object behind it: the resolver
    -- reports the guard's tile one step beyond the tapped counter tile,
    -- never the counter tile itself. Accept that single extension so a
    -- tap on the counter walks up and talks across it. A tap that lands
    -- on the guard's own tile (the picker falls through to the floor
    -- when the sprite rect is missed) needs the symmetric entry: the
    -- counter-front stand two steps away from the guard answers with the
    -- guard, so the interaction approaches reach one step farther, like
    -- actor targets behind counters. The extension stays counter-gated:
    -- a positively non-counter tile never answers for a neighbor object,
    -- so tapping empty ground beside an NPC cannot route around it.
    if intent.kind == "object" and tappedIsCounter ~= false then
      local distance = math.abs(intent.targetFieldX - target.fieldX) + math.abs(intent.targetFieldZ - target.fieldZ)
      if distance == 1 then
        return true
      end
    end
    return false
  end
  interactMatch = matchLiveTileIntent
  return {
    kind = "tile",
    fieldX = target.fieldX,
    fieldZ = target.fieldZ,
    surfaceId = surfaceId,
    uncoveredOnly = target.kind == "uncovered",
    interact = {
      approaches = actorApproachCells(target.fieldX, target.fieldZ),
      -- The planner only calls this for a production resolver intent from
      -- an approach cell facing the tapped tile: that is exactly the tile's
      -- facing interaction (object, compatible background including an
      -- uncollected hidden item, or metatile script). The distance-2
      -- ring covers the guard-behind-counter entry above; ordinary tiles
      -- never match from there because their facing interaction answers
      -- from the adjacent stand alone. Touch-selected requests reuse
      -- this seam with the classification-time identity.
      match = interactMatch,
    },
  }
end

-- Whether the live input path still admits the touch-selected warp edge:
-- same selected tile through the ordinary trigger. Fails closed when the
-- session query cannot express the live warp.
---@param self FieldNavigation
---@param query FieldNavigationQuery live session query context
---@param direction string terminal edge direction
---@param goal FieldRoutePlannerGoal entry goal
---@return boolean
local function assistedEntryAdmitted(self, query, direction, goal)
  local assistance = activeAssistance(self)
  if assistance == nil or assistance.kind ~= "warp" then
    return true
  end
  -- A selected step warp never admits through the input-entry lane.
  if assistance.identity ~= nil and assistance.identity.entry == "step" then
    return false
  end
  local liveWarpTarget = query.liveWarpTarget
  if type(liveWarpTarget) ~= "function" then
    return false
  end
  local warp = liveWarpTarget(direction)
  if warp == nil or warp.fieldX ~= goal.targetX or warp.fieldZ ~= goal.targetZ then
    return false
  end
  -- Revalidate the canonical warp identity (kind/map) when the session
  -- exposes the full probe; coordinates alone must not substitute an
  -- input entry for a different warp at the same tile.
  if type(query.inputWarp) == "function" and query.player ~= nil then
    local full = query.inputWarp(query.player.fieldX, query.player.fieldZ, direction)
    if full == nil then
      return false
    end
    return warpIdentityMatches(full, assistance.identity, query.mapId)
  end
  return true
end

-- Whether the concluding step onto a step-only warp tile still selects the
-- touch-chosen warp through the ordinary step path. Fails closed when the
-- session query cannot express the live step warp.
---@param self FieldNavigation
---@param query FieldNavigationQuery live session query context
---@param step FieldRoutePlannerStep concluding step onto the selected tile
---@return boolean
local function assistedFinalTileAdmitted(self, query, step)
  local assistance = activeAssistance(self)
  if assistance == nil then
    return true
  end
  if assistance.kind ~= "warp" or assistance.identity.entry ~= "step" then
    return false
  end
  local stepWarp = query.stepWarp
  if type(stepWarp) ~= "function" then
    return false
  end
  local warp = stepWarp(step.fieldX, step.fieldZ, step.direction)
  return warp ~= nil and warpIdentityMatches(warp, assistance.identity, query.mapId)
end

-- Applies a settled search result to the request. Returns true when a route
-- is now in flight, false when the request ended.
---@param query FieldNavigationQuery live session query context
---@param goal FieldRoutePlannerGoal goal owned by the settled search
---@param result FieldRoutePlannerResult settled route result
---@return boolean
function FieldNavigation:_applyPlanResult(query, goal, result)
  if result.status == "exact" then
    self.goal = goal
    self.finalIntent = result.finalIntent
    self.steps = result.steps
    self.cursor = 1
    self.pending = nil
    self.finalFacing = result.finalFacing
    self.allowsAction = result.action == true
    self.terminal = result.terminal
    self.terminalEmitted = false
    self.boundaryCrossing = nil
    self.boundaryEmitted = false
    self.actionEmitted = false
    self.planMapId = query.mapId
    self.inFlight = true
    return true
  end
  if result.status == "boundary" and result.terminal ~= nil then
    self.goal = goal
    self.steps = result.steps
    self.cursor = 1
    self.pending = nil
    self.finalFacing = nil
    self.allowsAction = false
    self.terminal = nil
    self.terminalEmitted = false
    self.boundaryCrossing = result.terminal.direction
    self.boundaryEmitted = false
    self.actionEmitted = false
    self.planMapId = query.mapId
    self.inFlight = true
    return true
  end
  if result.status == "partial" and #result.steps > 0 then
    -- A touch-selected target never settles for a partial walk: without a
    -- complete route the request fails instead of stepping onto another
    -- warp or coordinate trigger. Boundary continuations below stay
    -- available because they retain the selected identity.
    if activeAssistance(self) ~= nil then
      self:_fail()
      return false
    end
    self.goal = goal
    self.steps = result.steps
    self.cursor = 1
    self.pending = nil
    self.finalFacing = nil
    self.allowsAction = false
    self.terminal = nil
    self.terminalEmitted = false
    self.boundaryCrossing = nil
    self.boundaryEmitted = false
    self.warpCrossing = nil
    self.triggerCrossing = nil
    self.actionEmitted = false
    self.planMapId = query.mapId
    self.inFlight = true
    self.partial = true
    return true
  end
  if goal.kind == "tile" then
    -- A touch-selected target never holds an unreachable tap for an
    -- arrival warp or trigger: no path means failure, not a different
    -- terminal.
    if activeAssistance(self) ~= nil then
      self:_fail()
      return false
    end
    -- An unreachable tile tap with no walkable progress still holds the
    -- request through arrival: the tail below offers a live warp from the
    -- stand tile (a tap there would warp) instead of failing outright.
    -- Actor and entry goals keep their terminal failure.
    self.goal = goal
    self.steps = {}
    self.cursor = 1
    self.pending = nil
    self.finalFacing = nil
    self.allowsAction = false
    self.terminal = nil
    self.terminalEmitted = false
    self.boundaryCrossing = nil
    self.boundaryEmitted = false
    self.warpCrossing = nil
    self.triggerCrossing = nil
    self.actionEmitted = false
    self.planMapId = query.mapId
    self.inFlight = true
    self.partial = true
    return true
  end
  self:_fail()
  return false
end

-- Advances (or starts) the request's search inside the shared budgets and the
-- caller's per-tick work slice. Returns true when a route result settled and
-- applied, false while a slice remains or the request ended.
---@param query FieldNavigationQuery live session query context
---@param budget { expansions: integer } remaining search work allowed in this call
---@return boolean
function FieldNavigation:_plan(query, budget)
  local player = query.player
  local search = self.planSearch
  if search ~= nil then
    local start = assert(self.planStart, "an in-progress plan retains its start state")
    local stale = start.fieldX ~= player.fieldX
      or start.fieldZ ~= player.fieldZ
      or start.surfaceId ~= player.surfaceId
      or start.worldY ~= player.worldY
      or start.mode ~= query.mode
      or start.mapId ~= query.mapId
    if stale then
      search = nil
      self.planSearch = nil
      self.planGoal = nil
      self.planStart = nil
    end
  end
  if search == nil then
    self:_resetRoute()
    if self.budgets.searches >= self.limits.maxSearches then
      self:_fail()
      return false
    end
    if self.budgets.expanded >= self.limits.maxExpandedTotal then
      self:_fail()
      return false
    end
    local builtGoal = self:_buildGoal(query)
    if builtGoal == nil then
      self:_fail()
      return false
    end
    local remainingTotal = self.limits.maxExpandedTotal - self.budgets.expanded
    local perSearch = math.min(self.limits.maxExpandedPerSearch, remainingTotal)
    local remainingEdges = self.limits.maxEdges - self.budgets.edges
    if remainingEdges < 0 then
      remainingEdges = 0
    end
    self.planGoal = builtGoal
    self.planStart = {
      fieldX = player.fieldX,
      fieldZ = player.fieldZ,
      surfaceId = player.surfaceId,
      worldY = player.worldY,
      mode = query.mode,
      mapId = query.mapId,
    }
    search = FieldRoutePlanner.newSearch({
      map = query.map,
      occupancy = query.occupancy,
      mode = query.mode,
      start = {
        fieldX = player.fieldX,
        fieldZ = player.fieldZ,
        surfaceId = player.surfaceId,
        worldY = player.worldY,
        facing = player.facing,
      },
      isTerminal = query.isTerminal,
      resolveIntent = query.resolveIntent,
    }, builtGoal, { maxExpanded = perSearch, maxEdges = remainingEdges })
    self.planSearch = search
    self.budgets.searches = self.budgets.searches + 1
  end
  local goal = assert(self.planGoal, "an active plan retains its goal")
  local expandedBefore = search:expandedCount()
  local result, work = search:advance(budget.expansions)
  local expandedAfter = search:expandedCount()
  self.budgets.expanded = self.budgets.expanded + (expandedAfter - expandedBefore)
  budget.expansions = math.max(0, budget.expansions - work)
  if result == nil then
    return false
  end
  self.planSearch = nil
  self.planGoal = nil
  self.planStart = nil
  return self:_applyPlanResult(query, goal, result)
end

-- The live input-path warp from the arrival stand, if the tile the
-- unreachable tap settled on is warp-eligible: the current facing first,
-- then fixed north/south/east/west order, so repeated arrivals agree.
-- Nil without a live-warp query or when no facing offers a trigger.
---@param query FieldNavigationQuery live session query context
---@return string? warp direction
function FieldNavigation:_arrivalWarpDirection(query)
  local liveWarpTarget = query.liveWarpTarget
  if type(liveWarpTarget) ~= "function" then
    return nil
  end
  local first = query.player.facing
  if type(first) == "string" and liveWarpTarget(first) ~= nil then
    return first
  end
  for _, facing in ipairs({ "north", "south", "east", "west" }) do
    if facing ~= first and liveWarpTarget(facing) ~= nil then
      return facing
    end
  end
  return nil
end

-- The live ordinary step onto an adjacent warp tile from the arrival
-- stand, when the step shortens the Manhattan distance to the goal.
-- Standing input warps (east/west/south entrances and stairs) need a
-- directional press from the warp tile itself, so the arrival first walks
-- onto the tile without retiring the request; the next tick's warp check
-- then fires the press. Nil without a goal, without directional
-- admission, without a warp-tile query, or when no adjacent warp step
-- makes progress toward the goal.
---@param query FieldNavigationQuery live session query context
---@return string? warp-step direction
function FieldNavigation:_arrivalWarpStepDirection(query)
  local goal = self.goal
  if goal == nil then
    return nil
  end
  local resolveDirection = query.resolveDirection
  local isTerminal = query.isTerminal
  local isWarpTile = query.isWarpTile
  if type(resolveDirection) ~= "function" or type(isTerminal) ~= "function" or type(isWarpTile) ~= "function" then
    return nil
  end
  local targetX, targetZ
  if goal.kind == "tile" then
    targetX, targetZ = goal.fieldX, goal.fieldZ
  elseif goal.targetX ~= nil and goal.targetZ ~= nil then
    targetX, targetZ = goal.targetX, goal.targetZ
  else
    return nil
  end
  if type(targetX) ~= "number" or type(targetZ) ~= "number" then
    return nil
  end
  local player = query.player
  local current = math.abs(player.fieldX - targetX) + math.abs(player.fieldZ - targetZ)
  local bestDirection = nil
  local bestDistance = nil
  for _, direction in ipairs({ "north", "south", "east", "west" }) do
    local resolved = resolveDirection(direction)
    if
      resolved ~= nil
      and resolved.kind == "step"
      and isTerminal(resolved.fieldX, resolved.fieldZ) == true
      and isWarpTile(resolved.fieldX, resolved.fieldZ) == true
    then
      local distance = math.abs(resolved.fieldX - targetX) + math.abs(resolved.fieldZ - targetZ)
      if distance < current and (bestDistance == nil or distance < bestDistance) then
        bestDirection = direction
        bestDistance = distance
      end
    end
  end
  return bestDirection
end

-- The live ordinary step into an active script-trigger tile from the
-- arrival stand, when the step shortens the Manhattan distance to the
-- goal: navigation stops after stepping into the zone so the arrival
-- script activates, instead of stopping before it. Among eligible
-- directions the closest to the goal wins, ties break in fixed
-- north/south/east/west order, so repeated arrivals agree. Nil without a
-- goal, without directional admission, or when no adjacent terminal step
-- makes progress toward the goal. Warp tiles never take this path: an
-- input-path warp needs its directional press after the step, which the
-- warp-step arrival above owns; a step-path warp fires on the step
-- itself through ordinary movement.
---@param query FieldNavigationQuery live session query context
---@return string? trigger direction
function FieldNavigation:_arrivalTriggerDirection(query)
  local goal = self.goal
  if goal == nil then
    return nil
  end
  local resolveDirection = query.resolveDirection
  local isTerminal = query.isTerminal
  if type(resolveDirection) ~= "function" or type(isTerminal) ~= "function" then
    return nil
  end
  local isWarpTile = query.isWarpTile
  local targetX, targetZ
  if goal.kind == "tile" then
    targetX, targetZ = goal.fieldX, goal.fieldZ
  elseif goal.targetX ~= nil and goal.targetZ ~= nil then
    targetX, targetZ = goal.targetX, goal.targetZ
  else
    return nil
  end
  if type(targetX) ~= "number" or type(targetZ) ~= "number" then
    return nil
  end
  local player = query.player
  local current = math.abs(player.fieldX - targetX) + math.abs(player.fieldZ - targetZ)
  local bestDirection = nil
  local bestDistance = nil
  for _, direction in ipairs({ "north", "south", "east", "west" }) do
    local resolved = resolveDirection(direction)
    if resolved ~= nil and resolved.kind == "step" and isTerminal(resolved.fieldX, resolved.fieldZ) == true then
      if type(isWarpTile) == "function" and isWarpTile(resolved.fieldX, resolved.fieldZ) == true then
        -- A warp tile needs its own arrival path, never a script-zone stop.
      else
        local distance = math.abs(resolved.fieldX - targetX) + math.abs(resolved.fieldZ - targetZ)
        if distance < current and (bestDistance == nil or distance < bestDistance) then
          bestDirection = direction
          bestDistance = distance
        end
      end
    end
  end
  return bestDirection
end

-- The facing from one stand tile toward an orthogonally adjacent tile, or
-- nil when the tiles are not adjacent.
---@param fromX integer
---@param fromZ integer
---@param toX integer
---@param toZ integer
---@return string? facing
local function adjacentFacing(fromX, fromZ, toX, toZ)
  local dx, dz = toX - fromX, toZ - fromZ
  if dx == 1 and dz == 0 then
    return "east"
  end
  if dx == -1 and dz == 0 then
    return "west"
  end
  if dx == 0 and dz == 1 then
    return "south"
  end
  if dx == 0 and dz == -1 then
    return "north"
  end
  return nil
end

-- Consumed route tail: terminal crossings, the one boundary step, the final
-- turn/action pair, an arrival warp for a partial approach that settles on a
-- warp-eligible tile, an arrival script-trigger step for a partial approach
-- whose only progress crosses an active terminal tile, a facing turn toward
-- an adjacent unreachable tapped tile, or a quiet end for plain walks and
-- failed partials.
-- The Action edge leaves only after a live resolver recheck confirms the
-- expected identity; anything else replans (bounded) or ends.
---@param query FieldNavigationQuery live session query context
---@param budget { expansions: integer } remaining search work allowed in this call
---@return FieldNavigationIntent?
function FieldNavigation:_finalIntent(query, budget)
  local player = query.player
  if self.warpCrossing ~= nil or self.triggerCrossing ~= nil then
    -- The arrival warp edge rode the ordinary facing-trigger path, and the
    -- arrival trigger step rode ordinary movement into its script zone:
    -- the tick owner (transition, modal, movement, or coordinate script)
    -- retires the request, so a second sighting only ends it quietly with
    -- no failure to report.
    self:cancel()
    return nil
  end
  if self.terminal ~= nil then
    if self.terminalEmitted then
      -- The entry edge left no owner claim behind (blocked or stale):
      -- replan inside the shared budgets instead of retrying blindly.
      if not self:_plan(query, budget) then
        return nil
      end
      return self:_nextIntent(query, budget)
    end
    if self.budgets.edges >= self.limits.maxEdges then
      self:_fail()
      return nil
    end
    local goal = assert(self.goal, "an entry crossing retains its goal")
    assert(goal.kind == "entry", "terminal navigation edges are intended entries")
    local isIntendedEntry = assert(query.isLiveIntendedEntry, "entry routes require live input admission")
    if isIntendedEntry(self.terminal.direction, goal.targetX, goal.targetZ) ~= true then
      if not self:_plan(query, budget) then
        return nil
      end
      return self:_nextIntent(query, budget)
    end
    -- A touch-selected warp only crosses its own terminal edge: the live
    -- warp identity must still select the chosen warp.
    if not assistedEntryAdmitted(self, query, self.terminal.direction, goal) then
      self:_fail()
      return nil
    end
    self.terminalEmitted = true
    self.budgets.edges = self.budgets.edges + 1
    return { direction = self.terminal.direction }
  end
  if self.boundaryCrossing ~= nil then
    if self.boundaryEmitted then
      -- The crossing left the map unchanged (blocked): replan inside the
      -- shared budgets; a settled handoff is handled by the caller instead.
      if not self:_plan(query, budget) then
        return nil
      end
      return self:_nextIntent(query, budget)
    end
    if self.budgets.edges >= self.limits.maxEdges then
      self:_fail()
      return nil
    end
    local resolved =
      assert(query.resolveDirection, "navigation admission uses the live directional outcome")(self.boundaryCrossing)
    local goal = assert(self.goal, "a boundary continuation retains its goal")
    local targetX = goal.kind == "tile" and goal.fieldX or goal.targetX
    local targetZ = goal.kind == "tile" and goal.fieldZ or goal.targetZ
    if
      resolved == nil
      or (
        query.isTerminal(resolved.fieldX, resolved.fieldZ)
        and (resolved.fieldX ~= targetX or resolved.fieldZ ~= targetZ)
      )
    then
      if not self:_plan(query, budget) then
        return nil
      end
      return self:_nextIntent(query, budget)
    end
    self.boundaryEmitted = true
    self.budgets.edges = self.budgets.edges + 1
    return { direction = self.boundaryCrossing }
  end
  if self.allowsAction and self.finalFacing ~= nil then
    if self.actionEmitted then
      self:cancel()
      return nil
    end
    if player.facing ~= self.finalFacing then
      return { turn = self.finalFacing }
    end
    local resolveIntent = assert(query.resolveIntent, "the final action recheck requires the resolver query")
    local intent = resolveIntent(player.fieldX, player.fieldZ, player.surfaceId, player.worldY, player.facing)
    local matcher = nil
    if self.goal ~= nil then
      matcher = self.goal.match
      if matcher == nil and self.goal.interact ~= nil then
        matcher = self.goal.interact.match
      end
    end
    if
      intent ~= nil
      and matcher ~= nil
      and matcher(intent) == true
      and sameInteractionIdentity(self.finalIntent, intent)
    then
      self.actionEmitted = true
      return { action = true }
    end
    if not self:_plan(query, budget) then
      return nil
    end
    return self:_nextIntent(query, budget)
  end
  if self.partial then
    -- Partial routes never carry a touch-selected target: the planner
    -- gates them above, so reaching this tail with one is a defect, not a
    -- second chance at another terminal.
    if activeAssistance(self) ~= nil then
      self:_fail()
      return nil
    end
    local warpDirection = self:_arrivalWarpDirection(query)
    if warpDirection ~= nil then
      if self.budgets.edges >= self.limits.maxEdges then
        self:_fail()
        return nil
      end
      self.warpCrossing = { direction = warpDirection }
      self.budgets.edges = self.budgets.edges + 1
      return { direction = warpDirection }
    end
    local warpStepDirection = self:_arrivalWarpStepDirection(query)
    if warpStepDirection ~= nil then
      if self.budgets.edges >= self.limits.maxEdges then
        self:_fail()
        return nil
      end
      -- No crossing is set: the step only parks the player on the warp
      -- tile, and the next tick's warp check fires the press. Retiring
      -- here would cancel before the press, stranding input-path east,
      -- west, and south entrances tapped from beyond.
      self.budgets.edges = self.budgets.edges + 1
      return { direction = warpStepDirection }
    end
    local triggerDirection = self:_arrivalTriggerDirection(query)
    if triggerDirection ~= nil then
      if self.budgets.edges >= self.limits.maxEdges then
        self:_fail()
        return nil
      end
      self.triggerCrossing = { direction = triggerDirection }
      self.budgets.edges = self.budgets.edges + 1
      return { direction = triggerDirection }
    end
    if not self.arrivalTurnEmitted and self.goal ~= nil and self.goal.kind == "tile" then
      local facing = adjacentFacing(player.fieldX, player.fieldZ, self.goal.fieldX, self.goal.fieldZ)
      if facing ~= nil and player.facing ~= facing then
        self.arrivalTurnEmitted = true
        return { turn = facing }
      end
    end
    self:_fail()
    return nil
  end
  -- A touch-selected interaction never degrades into a plain walk, and a
  -- touch-selected entry never ends quietly on its stand: without the
  -- final Action or terminal edge the request fails.
  local assistance = activeAssistance(self)
  if assistance ~= nil then
    if assistance.kind == "interaction" or (self.goal ~= nil and self.goal.kind == "entry") then
      self:_fail()
      return nil
    end
  end
  self:cancel()
  return nil
end

-- Live-verified completion for a tapped warp tile (entry goal only). When
-- the player stands on an enumerated approach whose facing the live input
-- path admits for the tapped target, emit that terminal direction; when an
-- approach IS the target cell itself (a standing warp tapped directly) and
-- the player is adjacent, emit the ordinary live step onto it so the next
-- tick completes above. Only the production predicates decide: a stale or
-- suppressed trigger emits nothing and the normal bounded flow resumes.
-- Never consumes search budgets; a terminal edge counts like any other
-- route tail. Every emission is preceded by a plan (or follows a commit),
-- so a refused or mismatched edge always costs a bounded replan first.
---@param query FieldNavigationQuery live session query context
---@return FieldNavigationIntent?
function FieldNavigation:_liveEntryCompletion(query)
  local goal = self.goal
  if goal == nil or goal.kind ~= "entry" then
    return nil
  end
  local player = query.player
  if type(query.isLiveIntendedEntry) == "function" then
    for _, approach in ipairs(goal.approaches or {}) do
      if player.fieldX == approach.fieldX and player.fieldZ == approach.fieldZ then
        if self.terminalEmitted and self.terminal ~= nil and self.terminal.direction == approach.facing then
          return nil
        end
        if
          query.isLiveIntendedEntry(approach.facing, goal.targetX, goal.targetZ) == true
          and assistedEntryAdmitted(self, query, approach.facing, goal)
        then
          if self.budgets.edges >= self.limits.maxEdges then
            self:_fail()
            return nil
          end
          self.terminal = { direction = approach.facing }
          self.terminalEmitted = true
          self.budgets.edges = self.budgets.edges + 1
          return { direction = approach.facing }
        end
      end
    end
  end
  local resolveDirection = query.resolveDirection
  if type(resolveDirection) ~= "function" then
    return nil
  end
  local targetOnApproach = false
  for _, approach in ipairs(goal.approaches or {}) do
    if approach.fieldX == goal.targetX and approach.fieldZ == goal.targetZ then
      targetOnApproach = true
      break
    end
  end
  if not targetOnApproach then
    return nil
  end
  if math.abs(player.fieldX - goal.targetX) + math.abs(player.fieldZ - goal.targetZ) ~= 1 then
    return nil
  end
  if self.budgets.edges >= self.limits.maxEdges then
    self:_fail()
    return nil
  end
  for _, direction in ipairs({ "north", "south", "east", "west" }) do
    local resolved = resolveDirection(direction)
    if
      resolved ~= nil
      and resolved.kind == "step"
      and resolved.fieldX == goal.targetX
      and resolved.fieldZ == goal.targetZ
      -- A stalled touch-selected entry only steps toward its own warp:
      -- the ordinary input path must still admit the selected terminal.
      and assistedEntryAdmitted(self, query, direction, goal)
    then
      self.pending = { fieldX = resolved.fieldX, fieldZ = resolved.fieldZ, surfaceId = resolved.surfaceId }
      return { direction = direction }
    end
  end
  return nil
end

-- The single ordinary intent for an admitted idle tick, or nil while
-- waiting, finished, or cancelled. Returned intents are one-edge values
-- ({ direction }, { turn }, or { action }); the controller holds no
-- hardware state and synthesizes no held keys. The caller merges at most
-- one intent per tick through the ordinary input path.
---@param query FieldNavigationQuery live session query context
---@return FieldNavigationIntent?
function FieldNavigation:nextIntent(query)
  return self:_nextIntent(query, { expansions = FieldNavigation.MAX_EXPANDED_PER_TICK })
end

---@param query FieldNavigationQuery live session query context
---@param budget { expansions: integer } remaining search work allowed in this call
---@return FieldNavigationIntent?
function FieldNavigation:_nextIntent(query, budget)
  if self.target == nil then
    return nil
  end
  -- A settled seamless handoff rebases the stable target or ends the
  -- request; only an in-flight route can observe one.
  if self.inFlight and query.mapId ~= nil and self.planMapId ~= nil and query.mapId ~= self.planMapId then
    if self.budgets.continuations >= self.limits.maxContinuations then
      self:_fail()
      return nil
    end
    self.budgets.continuations = self.budgets.continuations + 1
    self.planMapId = query.mapId
    if not self:_plan(query, budget) then
      return nil
    end
  end
  if not query.idle then
    return nil
  end
  if self.steps == nil then
    if not self:_plan(query, budget) then
      return nil
    end
  end
  -- A moving actor invalidates the planned approaches: replan (bounded)
  -- against its current tile, or end when it disappears.
  if self.goalLive ~= nil and self.target.kind == "actor" then
    local actorId = assert(self.target.actorId, "an actor request carries its actor identity")
    local live = query.actorTile(actorId)
    if live == nil or live.fieldX ~= self.goalLive.fieldX or live.fieldZ ~= self.goalLive.fieldZ then
      if not self:_plan(query, budget) then
        return nil
      end
    end
  end
  -- A tapped warp tile still completes when the walk portion stalls at
  -- its stand: the planner cannot always step onto the warp tile itself
  -- (probe/live surface or coverage divergence on that tile), but the
  -- production input path from the stand is authoritative. Runs before
  -- ordinary admission so a stalled entry never replans itself to death;
  -- plain walks and interactions never take this path.
  local entryIntent = self:_liveEntryCompletion(query)
  if entryIntent ~= nil then
    return entryIntent
  end
  local steps = assert(self.steps, "a planned request carries its steps")
  if self.cursor > #steps then
    return self:_finalIntent(query, budget)
  end
  if self.budgets.edges >= self.limits.maxEdges then
    self:_fail()
    return nil
  end
  local step = steps[self.cursor]
  local resolved =
    assert(query.resolveDirection, "navigation admission uses the live directional outcome")(step.direction)
  local goal = assert(self.goal, "in-flight navigation has a goal")
  if resolved ~= nil then
    assert(resolved.kind == "step" or resolved.kind == "trigger", "directional admission returns a typed outcome")
  end
  local intendedTrigger = resolved ~= nil
    and resolved.kind == "trigger"
    and goal.kind == "entry"
    and self.cursor == #steps
    and resolved.fieldX == goal.targetX
    and resolved.fieldZ == goal.targetZ
  local finalEntryApproach = resolved ~= nil
    and resolved.kind == "step"
    and goal.kind == "entry"
    and self.cursor == #steps
    and step.fieldX == goal.targetX
    and step.fieldZ == goal.targetZ
  -- A selected step warp only concludes through the live step path: the
  -- concluding step revalidates once, and a lost warp never degrades
  -- into an ordinary walk even when the tile is no longer a terminal.
  local selectedAssistance = activeAssistance(self)
  local selectedStepFinal = selectedAssistance ~= nil
    and selectedAssistance.kind == "warp"
    and selectedAssistance.identity ~= nil
    and selectedAssistance.identity.entry == "step"
    and goal.kind == "tile"
    and self.cursor == #steps
    and step.fieldX == goal.fieldX
    and step.fieldZ == goal.fieldZ
    and resolved ~= nil
    and resolved.kind == "step"
    and resolved.fieldX == step.fieldX
    and resolved.fieldZ == step.fieldZ
  local stepAdmitted = true
  if selectedStepFinal then
    stepAdmitted = assistedFinalTileAdmitted(self, query, step)
  end
  local finalSelectedTile = resolved ~= nil
    and resolved.kind == "step"
    and goal.kind == "tile"
    and self.cursor == #steps
    and step.fieldX == goal.fieldX
    and step.fieldZ == goal.fieldZ
    and (goal.surfaceId == nil or step.surfaceId == goal.surfaceId)
    and (not selectedStepFinal or stepAdmitted)
  if
    resolved == nil
    or (resolved.kind == "step" and (resolved.fieldX ~= step.fieldX or resolved.fieldZ ~= step.fieldZ))
    or (resolved.kind == "step" and step.surfaceId ~= nil and resolved.surfaceId ~= step.surfaceId)
    or (resolved.kind == "trigger" and not intendedTrigger)
    or (selectedStepFinal and not stepAdmitted)
    or (
      resolved.kind == "step"
      and query.isTerminal(resolved.fieldX, resolved.fieldZ)
      and not finalEntryApproach
      and not finalSelectedTile
    )
  then
    if not self:_plan(query, budget) then
      return nil
    end
    return self:_nextIntent(query, budget)
  end
  self.pending = { fieldX = step.fieldX, fieldZ = step.fieldZ, surfaceId = step.surfaceId }
  return { direction = step.direction }
end

-- Observes the actual committed landing after an emitted edge: an exact
-- match (including multi-tile ledge landings) advances the cursor, anything
-- else drops the plan so the next idle tick replans inside the shared
-- budgets. Blocked retries never count as executed movement.
---@param actual { fieldX: integer, fieldZ: integer, surfaceId: integer? } actual committed landing
function FieldNavigation:observeCommit(actual)
  local pending = self.pending
  self.pending = nil
  if pending == nil or self.target == nil or actual == nil then
    return
  end
  if actual.fieldX == pending.fieldX and actual.fieldZ == pending.fieldZ and actual.surfaceId == pending.surfaceId then
    self.cursor = self.cursor + 1
    self.budgets.edges = self.budgets.edges + 1
  else
    self.steps = nil
    self.pending = nil
  end
end

-- A submitted edge that leaves the player idle did not enter the movement
-- state machine. Drop the stale plan so the next request spends the normal
-- bounded search budget against current occupancy.
function FieldNavigation:observeRefusal()
  if self.pending == nil then
    return
  end
  self.pending = nil
  self.steps = nil
end

return FieldNavigation
