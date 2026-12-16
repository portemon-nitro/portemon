-- Strict cache contract for the normalized field-effect model and its assets.

local Contract = require("libs.assets.src.DerivedAssetContract")
local HoOhCinematicParts = require("libs.assets.src.field.HoOhCinematicParts")
local ModelAsset = require("libs.assets.src.model.ModelAsset")

local FieldEffectAssetCache = {}
FieldEffectAssetCache.FORMAT = Contract.fieldEffects.cacheFormat
local DIR = "data/generated/field/effects"
local INDEX = DIR .. "/index.lua"
local MARKER = DIR .. "/complete"
local ASSET_DIR = "assets/generated/field/effects"

local MARKER_PREFIX = FieldEffectAssetCache.FORMAT .. ":"

local function finiteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function validLifecycle(lifecycle, frameCount)
  if type(lifecycle) ~= "table" or type(lifecycle.mode) ~= "string" then
    return false
  end
  if lifecycle.mode == "hold_until_owner_moves" then
    return finiteNumber(lifecycle.holdFrame)
      and lifecycle.holdFrame >= 0
      and lifecycle.holdFrame == math.floor(lifecycle.holdFrame)
      and finiteNumber(frameCount)
      and lifecycle.holdFrame < frameCount
      and lifecycle.frameCount == nil
  elseif lifecycle.mode == "once" then
    return finiteNumber(lifecycle.frameCount)
      and lifecycle.frameCount >= 1
      and lifecycle.frameCount == math.floor(lifecycle.frameCount)
      and finiteNumber(frameCount)
      and lifecycle.frameCount == frameCount
      and lifecycle.holdFrame == nil
  end
  return false
end

local function validPlacement(offset)
  return type(offset) == "table" and finiteNumber(offset.x) and finiteNumber(offset.y) and finiteNumber(offset.z)
end

local function validSurfPresentation(presentation)
  if type(presentation) ~= "table" then
    return false
  end
  local fieldCount = 0
  for _ in pairs(presentation) do
    fieldCount = fieldCount + 1
  end
  if fieldCount ~= 5 then
    return false
  end
  if not validPlacement(presentation.initialPlayerOffset) then
    return false
  end
  if not validPlacement(presentation.playerBaseOffset) then
    return false
  end
  if not validPlacement(presentation.attachmentBaseOffset) then
    return false
  end
  local oscillator = presentation.oscillator
  if type(oscillator) ~= "table" then
    return false
  end
  local oscillatorCount = 0
  for _ in pairs(oscillator) do
    oscillatorCount = oscillatorCount + 1
  end
  if oscillatorCount ~= 4 then
    return false
  end
  if
    not finiteNumber(oscillator.initialY)
    or not finiteNumber(oscillator.minY)
    or not finiteNumber(oscillator.maxY)
    or not finiteNumber(oscillator.stepY)
  then
    return false
  end
  if oscillator.stepY <= 0 or oscillator.minY > oscillator.maxY then
    return false
  end
  if oscillator.initialY < oscillator.minY or oscillator.initialY > oscillator.maxY then
    return false
  end
  local yaw = presentation.yawDegrees
  if type(yaw) ~= "table" then
    return false
  end
  local yawCount = 0
  for _ in pairs(yaw) do
    yawCount = yawCount + 1
  end
  if yawCount ~= 4 then
    return false
  end
  return finiteNumber(yaw.north) and finiteNumber(yaw.south) and finiteNumber(yaw.west) and finiteNumber(yaw.east)
end

local function validSurfDefinition(definition, _)
  return type(definition) == "table"
    and type(definition.model) == "table"
    and definition.model.kind == "static"
    and type(definition.lifecycle) == "nil"
    and validSurfPresentation(definition.presentation)
end

local function validScriptMoveEffects(definition)
  if type(definition) ~= "table" or type(definition.models) ~= "table" or #definition.models ~= 9 then
    return false
  end
  local keys = {
    "cut",
    "rock_smash",
    "headbutt",
    "sweet_scent",
    "waterfall_splash",
    "waterfall_loop",
    "whirlpool",
    "rock_climb_attachment",
    "fly_with_follower",
  }
  -- The compiler omits source clips without tracks and verifies the surviving
  -- clips preserve the source completion duration.
  local animationCounts = { 3, 4, 2, 3, 2, 2, 1, 0, 2 }
  local descriptorKeys = {}
  for index, move in ipairs(keys) do
    local descriptor = definition.models[index]
    local expectedKey = "field-effect:script-move:" .. move
    local animationCount = descriptor and type(descriptor.animations) == "table" and #descriptor.animations or nil
    local expectedAnimationCount = animationCounts[index]
    if
      type(descriptor) ~= "table"
      or descriptor.key ~= expectedKey
      or descriptor.kind ~= "nitro-dynamic"
      or type(descriptor.animations) ~= "table"
      or expectedAnimationCount == 0 and animationCount ~= 0
      or expectedAnimationCount > 0 and (animationCount == 0 or animationCount > expectedAnimationCount)
    then
      return false
    end
    descriptorKeys[move] = expectedKey
    for _, animation in ipairs(descriptor.animations) do
      if
        type(animation) ~= "table"
        or type(animation.id) ~= "string"
        or animation.id == ""
        or not finiteNumber(animation.frameCount)
        or animation.frameCount < 1
        or animation.frameCount ~= math.floor(animation.frameCount)
      then
        return false
      end
    end
  end
  if type(definition.modelByMove) ~= "table" then
    return false
  end
  if definition.modelByMove.rock_debris ~= descriptorKeys.rock_smash then
    return false
  end
  for move, descriptorKey in pairs(definition.modelByMove) do
    if move ~= "rock_debris" and descriptorKeys[move] ~= descriptorKey then
      return false
    end
    if move ~= "rock_debris" then
      descriptorKeys[move] = nil
    end
  end
  return next(descriptorKeys) == nil
end

-- Shared by the single-model animated effects (grass, trainer reveal,
-- follower reaction): exactly one dynamic model carrying one compiled clip.
-- Each caller keeps its own lifecycle mode and effect-specific metadata
-- restrictions; this helper only unifies the repeated shape check.
local function singleDynamicClip(model)
  if type(model) ~= "table" or model.kind ~= "nitro-dynamic" then
    return nil
  end
  local animations = model.animations
  local clip = type(animations) == "table" and animations[1]
  if type(animations) ~= "table" or #animations ~= 1 or type(clip) ~= "table" then
    return nil
  end
  return clip
end

-- The expected lifecycle for the single clip plus the normalized placement
-- offset shared by grass and trainer reveal.
local function validSingleClipPlacement(definition, expectedMode)
  local clip = singleDynamicClip(definition.model)
  if clip == nil then
    return false
  end
  local lifecycle = definition.lifecycle
  if type(lifecycle) ~= "table" or lifecycle.mode ~= expectedMode then
    return false
  end
  return validLifecycle(lifecycle, clip.frameCount) and validPlacement(definition.placementOffset)
end

local function validGrassDefinition(definition, _)
  if type(definition.lifetime) ~= "nil" or type(definition.animation) ~= "nil" then
    return false
  end
  return validSingleClipPlacement(definition, "hold_until_owner_moves")
end

local function validTrainerRevealDefinition(definition, _)
  if type(definition.lifetime) ~= "nil" or type(definition.animation) ~= "nil" then
    return false
  end
  return validSingleClipPlacement(definition, "once")
end

-- The follower-transition definition: exactly two compiled models (one
-- static companion, one animated model carrying the single source clip),
-- the once lifecycle with the traced prelude tick count and the exact
-- compiled clip frame count, and the normalized placement offset.
local function validTransitionDefinition(definition, _)
  if type(definition.lifetime) ~= "nil" or type(definition.animation) ~= "nil" then
    return false
  end
  if type(definition.models) ~= "table" or #definition.models ~= 2 then
    return false
  end
  local animatedClip = nil
  for _, model in ipairs(definition.models) do
    if type(model) ~= "table" then
      return false
    end
    if model.kind == "nitro-dynamic" then
      if animatedClip ~= nil then
        return false
      end
      local animations = model.animations
      local clip = type(animations) == "table" and animations[1]
      if type(animations) ~= "table" or #animations ~= 1 or type(clip) ~= "table" then
        return false
      end
      animatedClip = clip
    elseif model.kind ~= "static" then
      return false
    end
  end
  if animatedClip == nil then
    return false
  end
  if type(definition.model) ~= "nil" then
    return false
  end
  local lifecycle = definition.lifecycle
  if type(lifecycle) ~= "table" or lifecycle.mode ~= "once" or lifecycle.preludeTicks ~= 2 then
    return false
  end
  return validLifecycle(lifecycle, animatedClip.frameCount) and validPlacement(definition.placementOffset)
end

local function validReactionDefinition(definition, kind)
  local selector = assert(kind:match("^follower_reaction_(%d+)$"))
  if type(definition) ~= "table" or definition.definition ~= kind then
    return false
  end
  local fieldCount = 0
  for _ in pairs(definition) do
    fieldCount = fieldCount + 1
  end
  if fieldCount ~= 3 then
    return false
  end
  local model = definition.model
  local clip = singleDynamicClip(model)
  if clip == nil then
    return false
  end
  if model.key ~= "field-effect:follower-reaction-" .. selector or type(model.dynamic) ~= "table" then
    return false
  end
  if clip.category ~= "material" or clip.kind ~= "pattern" then
    return false
  end
  local lifecycle = definition.lifecycle
  if type(lifecycle) ~= "table" or lifecycle.mode ~= "once" then
    return false
  end
  return validLifecycle(lifecycle, clip.frameCount)
end

local function validPokemonCenterHealDefinition(definition, _)
  local fieldCount = 0
  local allowed = {
    models = true,
    anchorModelKey = true,
    machineModelKey = true,
    ballAnimation = true,
    machineAnimation = true,
    machineAnimationFrameCount = true,
    ballPositions = true,
    spawnIntervalSourceFrames = true,
    placementSound = true,
    fanfare = true,
  }
  for key in pairs(definition) do
    fieldCount = fieldCount + 1
    if not allowed[key] then
      return false
    end
  end
  if fieldCount ~= 10 then
    return false
  end
  if type(definition.models) ~= "table" or #definition.models ~= 1 then
    return false
  end
  local model = definition.models[1]
  if
    type(model) ~= "table"
    or model.kind ~= "nitro-dynamic"
    or type(model.animations) ~= "table"
    or #model.animations ~= 1
  then
    return false
  end
  if
    type(definition.anchorModelKey) ~= "string"
    or definition.anchorModelKey == ""
    or type(definition.machineModelKey) ~= "string"
    or definition.machineModelKey == ""
    or definition.anchorModelKey == definition.machineModelKey
  then
    return false
  end
  if
    type(definition.ballAnimation) ~= "string"
    or definition.ballAnimation == ""
    or type(definition.machineAnimation) ~= "string"
    or definition.machineAnimation == ""
  then
    return false
  end
  local ballClip = model.animations[1]
  if ballClip.name ~= definition.ballAnimation and ballClip.id ~= definition.ballAnimation then
    return false
  end
  local machineFrameCount = definition.machineAnimationFrameCount
  if
    not finiteNumber(machineFrameCount)
    or machineFrameCount < 1
    or machineFrameCount ~= math.floor(machineFrameCount)
  then
    return false
  end
  if definition.spawnIntervalSourceFrames ~= 12 then
    return false
  end
  if definition.placementSound ~= "SEQ_SE_DP_BOWA" or definition.fanfare ~= "SEQ_ME_ASA" then
    return false
  end
  local positions = definition.ballPositions
  if type(positions) ~= "table" or #positions ~= 6 then
    return false
  end
  local expected = {
    { x = -0.28125, y = 0.75, z = -0.28125 },
    { x = 0.28125, y = 0.75, z = -0.28125 },
    { x = -0.28125, y = 0.75, z = 0 },
    { x = 0.28125, y = 0.75, z = 0 },
    { x = -0.28125, y = 0.75, z = 0.28125 },
    { x = 0.28125, y = 0.75, z = 0.28125 },
  }
  local expectedRoles = { "northwest", "northeast", "west", "east", "southwest", "southeast" }
  for index, position in ipairs(positions) do
    if type(position) ~= "table" or position.role ~= expectedRoles[index] then
      return false
    end
    local offset = position.offset
    local source = expected[index]
    if not validPlacement(offset) or offset.x ~= source.x or offset.y ~= source.y or offset.z ~= source.z then
      return false
    end
    local count = 0
    for key in pairs(position) do
      count = count + 1
      if key ~= "role" and key ~= "offset" then
        return false
      end
    end
    if count ~= 2 then
      return false
    end
  end
  return true
end

-- The League ending's Hall of Fame machine: the ball model with its one source
-- one-shot clip, the machine's build model the scene anchors on, the six
-- gHallOfFameBallOffsets placements and the source 15-frame spacing.
---@param definition table<string, unknown>
---@return boolean
local function validHallOfFameDefinition(definition)
  local allowed = {
    machineModelMemberId = true,
    models = true,
    ballAnimation = true,
    ballAnimationFrameCount = true,
    ballPositions = true,
    spawnIntervalSourceFrames = true,
    placementSound = true,
  }
  local fieldCount = 0
  for key in pairs(definition) do
    fieldCount = fieldCount + 1
    if not allowed[key] then
      return false
    end
  end
  if fieldCount ~= 7 then
    return false
  end
  if not finiteNumber(definition.machineModelMemberId) or definition.machineModelMemberId < 1 then
    return false
  end
  if type(definition.models) ~= "table" or #definition.models ~= 1 then
    return false
  end
  local model = definition.models[1]
  if
    type(model) ~= "table"
    or model.kind ~= "nitro-dynamic"
    or type(model.animations) ~= "table"
    or #model.animations ~= 1
  then
    return false
  end
  local clip = model.animations[1]
  if type(definition.ballAnimation) ~= "string" or definition.ballAnimation == "" then
    return false
  end
  if clip.name ~= definition.ballAnimation and clip.id ~= definition.ballAnimation then
    return false
  end
  local frames = definition.ballAnimationFrameCount
  if not finiteNumber(frames) or frames < 1 or frames ~= math.floor(frames) then
    return false
  end
  if definition.spawnIntervalSourceFrames ~= 15 then
    return false
  end
  if definition.placementSound ~= "SEQ_SE_DP_BOWA" then
    return false
  end
  local positions = definition.ballPositions
  if type(positions) ~= "table" or #positions ~= 6 then
    return false
  end
  local expected = {
    { x = -0.28125, y = 0.75, z = -0.28125 },
    { x = 0.28125, y = 0.75, z = -0.28125 },
    { x = -0.28125, y = 0.75, z = 0 },
    { x = 0.28125, y = 0.75, z = 0 },
    { x = -0.28125, y = 0.75, z = 0.28125 },
    { x = 0.28125, y = 0.75, z = 0.28125 },
  }
  local expectedRoles = { "northwest", "northeast", "west", "east", "southwest", "southeast" }
  for index, position in ipairs(positions) do
    if type(position) ~= "table" or position.role ~= expectedRoles[index] then
      return false
    end
    local offset = position.offset
    local want = expected[index]
    if not validPlacement(offset) or offset.x ~= want.x or offset.y ~= want.y or offset.z ~= want.z then
      return false
    end
    local count = 0
    for key in pairs(position) do
      count = count + 1
      if key ~= "role" and key ~= "offset" then
        return false
      end
    end
    if count ~= 2 then
      return false
    end
  end
  return true
end

local function validCelebiTimeTravelDefinition(definition, _)
  if type(definition) ~= "table" or type(definition.model) ~= "table" then
    return false
  end
  local definitionFields = 0
  for key in pairs(definition) do
    definitionFields = definitionFields + 1
    if key ~= "model" then
      return false
    end
  end
  if definitionFields ~= 1 then
    return false
  end
  local model = definition.model
  if model.kind ~= "nitro-dynamic" or model.key ~= "field-effect:celebi-time-travel" then
    return false
  end
  local expected = {
    { id = "celebi.joint", category = "joint", kind = "trs" },
    { id = "celebi.pattern", category = "material", kind = "pattern" },
    { id = "celebi.srt", category = "material", kind = "texsrt" },
  }
  if type(model.animations) ~= "table" or #model.animations ~= #expected then
    return false
  end
  for index, selector in ipairs(expected) do
    local clip = model.animations[index]
    if
      type(clip) ~= "table"
      or clip.id ~= selector.id
      or clip.category ~= selector.category
      or clip.kind ~= selector.kind
      or type(clip.name) ~= "string"
      or type(clip.semanticNames) ~= "table"
      or #clip.semanticNames ~= 1
      or clip.semanticNames[1] ~= selector.id
      or not finiteNumber(clip.frameCount)
      or clip.frameCount < 1
      or clip.frameCount ~= math.floor(clip.frameCount)
    then
      return false
    end
  end
  return true
end

-- The Ho-Oh appearance record is published in parts so a phase loads only
-- what it uses: a core (the five non-cinematic models, the leaf overlay, and
-- a clip summary), and per cinematic shot one shared part plus one overlay
-- per time-of-day variant (see HoOhCinematicParts).
local HOOH_CORE_MODELS = {
  { key = "field-effect:ho-oh-appearance:bellRising", clips = 6 },
  { key = "field-effect:ho-oh-appearance:bellShimmer", clips = 2 },
  { key = "field-effect:ho-oh-appearance:cornerBells", clips = 1 },
  { key = "field-effect:ho-oh-appearance:birdApproach", clips = 3 },
  { key = "field-effect:ho-oh-appearance:wavesEffect", clips = 2 },
}
local HOOH_SHOT_CLIPS = { first = 4, second = 3 }
local HOOH_SHOTS = { "first", "second" }
local HOOH_VARIANT_COUNT = 3
local LUGIA_MODELS = {
  { key = "field-effect:lugia-appearance:eyeGlimmer", clips = 3 },
  { key = "field-effect:lugia-appearance:cinematic.lugia.0", clips = 4 },
  { key = "field-effect:lugia-appearance:cinematic.lugia.1", clips = 1 },
}

---@param shot string "first" or "second"
---@param variant integer? 0..2, or nil for the shot's shared part
---@return string kind the field-effect inventory key of that part
function FieldEffectAssetCache.hoOhCinematicKind(shot, variant)
  assert(HOOH_SHOT_CLIPS[shot] ~= nil, "unknown Ho-Oh cinematic shot")
  if variant == nil then
    return "ho_oh_cinematic_" .. shot .. "_shared"
  end
  assert(
    type(variant) == "number" and variant % 1 == 0 and variant >= 0 and variant < HOOH_VARIANT_COUNT,
    "unknown Ho-Oh cinematic variant"
  )
  return "ho_oh_cinematic_" .. shot .. "_" .. variant
end

---@return string[] kinds every cinematic part kind, shared parts and overlays
function FieldEffectAssetCache.hoOhPartKinds()
  local kinds = {}
  for _, shot in ipairs(HOOH_SHOTS) do
    kinds[#kinds + 1] = FieldEffectAssetCache.hoOhCinematicKind(shot)
    for variant = 0, HOOH_VARIANT_COUNT - 1 do
      kinds[#kinds + 1] = FieldEffectAssetCache.hoOhCinematicKind(shot, variant)
    end
  end
  return kinds
end

local function hasExactKeys(value, keys, optionalKeys)
  if type(value) ~= "table" then
    return false
  end
  local allowed = {}
  for _, key in ipairs(keys) do
    allowed[key] = true
  end
  for _, key in ipairs(optionalKeys or {}) do
    allowed[key] = true
  end
  for key in pairs(value) do
    if not allowed[key] then
      return false
    end
  end
  for _, key in ipairs(keys) do
    if value[key] == nil then
      return false
    end
  end
  return true
end

-- A mechanism prop (and the Rocket hideout's script-driven traps, which share
-- the shape) publishes exactly its own compiled model and the clips its
-- anim-list record declares; where the prop stands is runtime geometry of the
-- mechanism, not a generated placement. One joint clip is required, and a
-- source record may carry one clip per additional channel on the same model
-- (the poison trap's colour and the rock trap's texture-SRT channels share
-- their source records).
local MECHANISM_CLIP_KINDS = { trs = true, color = true, texsrt = true }
local function validMechanismPropDefinition(definition, _)
  if not hasExactKeys(definition, { "model" }) then
    return false
  end
  local model = definition.model
  if type(model) ~= "table" or model.kind ~= "nitro-dynamic" or type(model.animations) ~= "table" then
    return false
  end
  local seen = {}
  local joint = false
  for _, clip in ipairs(model.animations) do
    if type(clip) ~= "table" or MECHANISM_CLIP_KINDS[clip.kind] ~= true or seen[clip.kind] then
      return false
    end
    seen[clip.kind] = true
    joint = joint or clip.kind == "trs"
  end
  return joint
end

-- A mechanism prop the source registers no anim-list record for (the
-- Blackthorn gym's platforms) is a plain static build model: the mechanism owns
-- its whole motion, so the definition carries that one model and no clip.
local function validStaticMechanismPropDefinition(definition, _)
  if not hasExactKeys(definition, { "model" }) then
    return false
  end
  local model = definition.model
  return type(model) == "table" and model.kind == "static" and model.animations == nil
end

local function validClipSummary(clips, models)
  if not hasExactKeys(clips, { "frames", "cinematic" }) then
    return false
  end
  local expected = 0
  for _, model in ipairs(models) do
    for _, clip in ipairs(model.animations) do
      expected = expected + 1
      if clips.frames[clip.id] ~= clip.frameCount then
        return false
      end
    end
  end
  local count = 0
  for _ in pairs(clips.frames) do
    count = count + 1
  end
  if count ~= expected or not hasExactKeys(clips.cinematic, HOOH_SHOTS) then
    return false
  end
  for _, shot in ipairs(HOOH_SHOTS) do
    local frames = clips.cinematic[shot]
    if type(frames) ~= "table" or #frames ~= HOOH_VARIANT_COUNT then
      return false
    end
    for _, shotFrames in ipairs(frames) do
      if not finiteNumber(shotFrames) or shotFrames <= 0 then
        return false
      end
    end
  end
  return true
end

local function validHoOhAppearanceDefinition(definition, _)
  if
    not hasExactKeys(definition, { "models", "clips" })
    and not hasExactKeys(definition, { "models", "clips", "leaves" })
  then
    return false
  end
  if type(definition.models) ~= "table" or #definition.models ~= #HOOH_CORE_MODELS then
    return false
  end
  for index, expected in ipairs(HOOH_CORE_MODELS) do
    local model = definition.models[index]
    if
      type(model) ~= "table"
      or model.kind ~= "nitro-dynamic"
      or model.key ~= expected.key
      or type(model.animations) ~= "table"
      or #model.animations ~= expected.clips
    then
      return false
    end
    for _, clip in ipairs(model.animations) do
      if type(clip) ~= "table" or type(clip.id) ~= "string" or type(clip.frameCount) ~= "number" then
        return false
      end
    end
  end
  if not validClipSummary(definition.clips, definition.models) then
    return false
  end
  if definition.leaves ~= nil then
    local leaves = definition.leaves
    if type(leaves) ~= "table" then
      return false
    end
    for key in pairs(leaves) do
      if key ~= "bg2" and key ~= "bg3" then
        return false
      end
    end
    for _, layerName in ipairs({ "bg2", "bg3" }) do
      local layer = leaves[layerName]
      if type(layer) ~= "table" or type(layer.frames) ~= "table" or #layer.frames ~= 6 then
        return false
      end
      for key in pairs(layer) do
        if key ~= "frames" then
          return false
        end
      end
      for _, frame in ipairs(layer.frames) do
        if
          type(frame) ~= "table"
          or type(frame.path) ~= "string"
          or not frame.path:match("^assets/generated/field/effects/textures/[%da-f]+%.g4im$")
          or frame.width ~= 256
          or frame.height ~= 256
        then
          return false
        end
        for key in pairs(frame) do
          if key ~= "path" and key ~= "width" and key ~= "height" then
            return false
          end
        end
      end
    end
  end
  return true
end

local function validLugiaAppearanceDefinition(definition, _)
  if not hasExactKeys(definition, { "models" }) or type(definition.models) ~= "table" then
    return false
  end
  if #definition.models ~= #LUGIA_MODELS then
    return false
  end
  for index, expected in ipairs(LUGIA_MODELS) do
    local model = definition.models[index]
    if
      type(model) ~= "table"
      or model.kind ~= "nitro-dynamic"
      or model.key ~= expected.key
      or type(model.animations) ~= "table"
      or #model.animations ~= expected.clips
    then
      return false
    end
    for _, clip in ipairs(model.animations) do
      if type(clip) ~= "table" or type(clip.id) ~= "string" or not finiteNumber(clip.frameCount) then
        return false
      end
    end
  end
  return true
end

local function validHoOhSharedPart(shot)
  local function validate(definition, _)
    if not hasExactKeys(definition, { "shot", "kind", "schema", "animations", "materials" }) then
      return false
    end
    if definition.shot ~= shot or definition.kind ~= "nitro-dynamic" then
      return false
    end
    if type(definition.animations) ~= "table" or #definition.animations ~= HOOH_SHOT_CLIPS[shot] then
      return false
    end
    for _, clip in ipairs(definition.animations) do
      if type(clip) ~= "table" or type(clip.frameCount) ~= "number" then
        return false
      end
    end
    return type(definition.materials) == "table"
  end
  return validate
end

local function validHoOhOverlayPart(shot, variant)
  local function validate(definition, _)
    if
      not hasExactKeys(
        definition,
        { "shot", "variant", "key", "dynamic", "clipStrings", "materialTextures" },
        { "memberId" }
      )
    then
      return false
    end
    if
      definition.shot ~= shot
      or definition.variant ~= variant
      or definition.key ~= string.format("field-effect:ho-oh-appearance:cinematic.%s.%d", shot, variant)
      or type(definition.dynamic) ~= "table"
      or type(definition.clipStrings) ~= "table"
      or #definition.clipStrings ~= HOOH_SHOT_CLIPS[shot]
      or type(definition.materialTextures) ~= "table"
    then
      return false
    end
    for _, strings in ipairs(definition.clipStrings) do
      if type(strings) ~= "table" or type(strings.id) ~= "string" then
        return false
      end
    end
    return true
  end
  return validate
end

-- A prepared screen overlay: one rasterized source tilemap the field paints
-- itself. It carries no model, so the publisher validates it through this
-- record instead of the model descriptor path.
local function validOverlayDefinition(definition, _)
  if not hasExactKeys(definition, { "overlay" }) or type(definition.overlay) ~= "table" then
    return false
  end
  local overlay = definition.overlay
  if not hasExactKeys(overlay, { "texture", "width", "height" }) then
    return false
  end
  if
    type(overlay.texture) ~= "string"
    or overlay.texture:match("^assets/generated/field/effects/textures/([0-9a-f]+)%.g4im$") == nil
  then
    return false
  end
  return finiteNumber(overlay.width)
    and finiteNumber(overlay.height)
    and overlay.width > 0
    and overlay.height > 0
    and overlay.width % 8 == 0
    and overlay.height % 8 == 0
end

local function validWarpDefinition(definition, _)
  return type(definition.lifetime) == "number" and definition.lifetime > 0
end

-- The single closed inventory of published field effects: each entry carries
-- its index key, the expected index entry kind, and the definition
-- validator. This table is the only source for required index coverage and
-- deterministic declaration checks below, and the fourteen follower
-- reactions are generated from the same builder so the declared set cannot
-- drift from the validated set.
-- One legendary-story scene: each part carries its normalized source model and
-- every phase's clips, longest duration and per-channel durations. The scenes
-- publish no placement of their own: the runtime mechanism owns every transform.
---@param expectedParts integer
---@return fun(definition: table<string, unknown>, kind: string): boolean
local function validLegendSceneDefinition(expectedParts)
  local function validate(definition, kind)
    if definition == nil or type(definition.parts) ~= "table" or #definition.parts ~= expectedParts then
      return false
    end
    for _, key in pairs({ "bgm", "timeline", "layers", "sprite" }) do
      if definition[key] ~= nil then
        return false
      end
    end
    if definition.sound ~= nil and (type(definition.sound) ~= "string" or definition.sound == "") then
      return false
    end
    for _, part in ipairs(definition.parts) do
      if type(part) ~= "table" or type(part.model) ~= "table" or type(part.clips) ~= "table" then
        return false
      end
      for role, clip in pairs(part.clips) do
        if type(role) ~= "string" or type(clip) ~= "table" or type(clip.ids) ~= "table" or #clip.ids == 0 then
          return false
        end
        if not finiteNumber(clip.frames) or clip.frames < 1 or clip.frames % 1 ~= 0 then
          return false
        end
        if type(clip.frameCounts) ~= "table" then
          return false
        end
        local longest = 0
        for _, id in ipairs(clip.ids) do
          if type(id) ~= "string" or id == "" then
            return false
          end
          local frames = clip.frameCounts[id]
          if not finiteNumber(frames) or frames < 1 or frames % 1 ~= 0 then
            return false
          end
          longest = math.max(longest, frames)
        end
        if longest ~= clip.frames then
          return false
        end
      end
    end
    assert(kind ~= nil, "legend scene validation names its kind")
    return true
  end
  return validate
end

-- Lance's departure publishes the Dragonite model and prepared 2D trainer/
-- flyer resources. Every image belongs to the effect bundle's texture root.
-- Sequences 1 and 3 are required states of one sprite; each frame owns its
-- own duration so the runtime clock cannot drift from a parallel array.
---@param definition table<string, unknown>
---@param kind string
---@return boolean
local function validLanceDepartureDefinition(definition, kind)
  if type(definition) ~= "table" or type(definition.model) ~= "table" or type(definition.clipIds) ~= "table" then
    return false
  end
  if #definition.clipIds == 0 or type(definition.trainerSequences) ~= "table" or type(definition.flyer) ~= "table" then
    return false
  end
  local texturePath = "^assets/generated/field/effects/textures/([0-9a-f]+)%.g4im$"
  local function validFrame(image)
    return type(image) == "table"
      and type(image.path) == "string"
      and image.path:match(texturePath) ~= nil
      and finiteNumber(image.width)
      and image.width > 0
      and finiteNumber(image.height)
      and image.height > 0
      and finiteNumber(image.offsetX)
      and finiteNumber(image.offsetY)
      and finiteNumber(image.duration)
      and image.duration >= 0
      and image.duration % 1 == 0
  end
  local function validSequence(record)
    if type(record) ~= "table" or type(record.frames) ~= "table" or #record.frames == 0 then
      return false
    end
    if record.playMode ~= nil and record.playMode ~= "forward" and record.playMode ~= "forward_loop" then
      return false
    end
    if record.loopStartFrameIdx ~= nil then
      if
        not finiteNumber(record.loopStartFrameIdx)
        or record.loopStartFrameIdx < 0
        or record.loopStartFrameIdx % 1 ~= 0
        or record.loopStartFrameIdx >= #record.frames
      then
        return false
      end
    end
    for _, frame in ipairs(record.frames) do
      if not validFrame(frame) then
        return false
      end
    end
    return true
  end
  for _, sequence in ipairs({ 1, 3 }) do
    if not validSequence(definition.trainerSequences[sequence]) then
      return false
    end
  end
  for _, id in ipairs(definition.clipIds) do
    if type(id) ~= "string" or id == "" then
      return false
    end
  end
  assert(kind ~= nil, "Lance departure validation names its kind")
  local flyer = definition.flyer
  if
    not (
      type(flyer) == "table"
      and type(flyer.path) == "string"
      and flyer.path:match(texturePath) ~= nil
      and finiteNumber(flyer.width)
      and flyer.width > 0
      and finiteNumber(flyer.height)
      and flyer.height > 0
      and finiteNumber(flyer.offsetX)
      and finiteNumber(flyer.offsetY)
    )
  then
    return false
  end
  local flyCutIn = definition.flyCutIn
  if type(flyCutIn) ~= "table" or type(flyCutIn.trainers) ~= "table" or type(flyCutIn.flyer) ~= "table" then
    return false
  end
  local function validSprite(image)
    return type(image) == "table"
      and type(image.path) == "string"
      and image.path:match(texturePath) ~= nil
      and finiteNumber(image.width)
      and image.width > 0
      and finiteNumber(image.height)
      and image.height > 0
      and finiteNumber(image.offsetX)
      and finiteNumber(image.offsetY)
  end
  for _, gender in ipairs({ "male", "female" }) do
    local trainer = flyCutIn.trainers[gender]
    if type(trainer) ~= "table" or type(trainer.sequences) ~= "table" then
      return false
    end
    for _, sequence in ipairs({ 1, 2, 3, 6 }) do
      if not validSequence(trainer.sequences[sequence]) then
        return false
      end
    end
  end
  return validSprite(flyCutIn.flyer)
end

-- The Arceus montage: the source's closed timeline, its own layers and one
-- prepared sprite image. Every prepared image travels under the effect bundle.
---@param definition table<string, unknown>
---@param kind string
---@return boolean
local function validArceusCinematicDefinition(definition, kind)
  if definition == nil or type(definition.timeline) ~= "table" or #definition.timeline == 0 then
    return false
  end
  if type(definition.layers) ~= "table" or type(definition.sprite) ~= "table" then
    return false
  end
  if type(definition.bgm) ~= "string" or definition.bgm == "" then
    return false
  end
  for _, command in ipairs(definition.timeline) do
    if type(command) ~= "table" or not finiteNumber(command[1]) or command[1] < 0 or command[1] > 19 then
      return false
    end
  end
  local texturePath = "^assets/generated/field/effects/textures/([0-9a-f]+)%.g4im$"
  for fileId, layer in pairs(definition.layers) do
    if not finiteNumber(fileId) or type(layer) ~= "table" or type(layer.path) ~= "string" then
      return false
    end
    if layer.path:match(texturePath) == nil or not finiteNumber(layer.width) or not finiteNumber(layer.height) then
      return false
    end
  end
  local sprite = definition.sprite
  if type(sprite.path) ~= "string" or sprite.path:match(texturePath) == nil then
    return false
  end
  assert(kind ~= nil, "montage validation names its kind")
  return finiteNumber(sprite.width) and finiteNumber(sprite.height) and sprite.width > 0 and sprite.height > 0
end

local function followerReactionEntry(selector)
  return {
    key = "follower_reaction_" .. selector,
    entryKind = "reaction",
    validator = validReactionDefinition,
  }
end

-- The legendary-story scene definitions this family publishes: the model scenes
-- and the one montage application.
FieldEffectAssetCache.LEGEND_SCENE_KINDS = {
  "legend_wing",
  "sinjoh_stage",
  "lighthouse_beam",
  "fuchsia_wall",
  "viridian_arrow",
  "sinjoh_unown",
  "sinjoh_egg",
  "arceus_cinematic",
}

---@param kind string
---@return string index entry kind
function FieldEffectAssetCache.legendSceneEntryKind(kind)
  return kind == "arceus_cinematic" and "montage" or "scene"
end

local FIELD_EFFECT_INVENTORY = {
  { key = "warp_entrance", entryKind = "model", validator = validWarpDefinition },
  { key = "tall_grass", entryKind = "animated_model", validator = validGrassDefinition },
  { key = "very_tall_grass", entryKind = "animated_model", validator = validGrassDefinition },
  { key = "trainer_reveal", entryKind = "animated_model", validator = validTrainerRevealDefinition },
  { key = "apricorn_regrowth", entryKind = "animated_model", validator = validTrainerRevealDefinition },
  { key = "violet_gym_car", entryKind = "animated_model", validator = validMechanismPropDefinition },
  { key = "azalea_gym_spinarak", entryKind = "animated_model", validator = validMechanismPropDefinition },
  { key = "blackthorn_gym_platform_wide", entryKind = "model", validator = validStaticMechanismPropDefinition },
  { key = "blackthorn_gym_platform_narrow", entryKind = "model", validator = validStaticMechanismPropDefinition },
  { key = "rocket_trap_electric", entryKind = "animated_model", validator = validMechanismPropDefinition },
  { key = "rocket_trap_poison", entryKind = "animated_model", validator = validMechanismPropDefinition },
  { key = "rocket_trap_rock", entryKind = "animated_model", validator = validMechanismPropDefinition },
  { key = "rocket_alarm_overlay", entryKind = "overlay", validator = validOverlayDefinition },
  { key = "surf_attachment", entryKind = "model", validator = validSurfDefinition },
  { key = "flash_darkness", entryKind = "model", validator = validStaticMechanismPropDefinition },
  { key = "script_move_effects", entryKind = "script_move_effects", validator = validScriptMoveEffects },
  { key = "follower_transition", entryKind = "transition", validator = validTransitionDefinition },
  { key = "pokemon_center_heal", entryKind = "healing", validator = validPokemonCenterHealDefinition },
  { key = "hall_of_fame_machine", entryKind = "hall_of_fame", validator = validHallOfFameDefinition },
  { key = "celebi_time_travel", entryKind = "cinematic", validator = validCelebiTimeTravelDefinition },
  { key = "ho_oh_appearance", entryKind = "cinematic", validator = validHoOhAppearanceDefinition },
  { key = "lugia_appearance", entryKind = "cinematic", validator = validLugiaAppearanceDefinition },
  { key = "legend_wing", entryKind = "scene", validator = validLegendSceneDefinition(2) },
  { key = "sinjoh_stage", entryKind = "scene", validator = validLegendSceneDefinition(3) },
  { key = "lighthouse_beam", entryKind = "scene", validator = validLegendSceneDefinition(1) },
  { key = "fuchsia_wall", entryKind = "scene", validator = validLegendSceneDefinition(12) },
  { key = "viridian_arrow", entryKind = "scene", validator = validLegendSceneDefinition(4) },
  { key = "sinjoh_unown", entryKind = "scene", validator = validLegendSceneDefinition(3) },
  { key = "sinjoh_egg", entryKind = "scene", validator = validLegendSceneDefinition(3) },
  { key = "lance_departure", entryKind = "lance_departure", validator = validLanceDepartureDefinition },
  { key = "arceus_cinematic", entryKind = "montage", validator = validArceusCinematicDefinition },
}
for selector = 1, 14 do
  FIELD_EFFECT_INVENTORY[#FIELD_EFFECT_INVENTORY + 1] = followerReactionEntry(selector)
end
-- Cinematic parts by kind: `variant` is nil for a shot's shared part.
local PART_SPECS = {} ---@type table<string, {shot: string, variant: integer?}>
for _, shot in ipairs(HOOH_SHOTS) do
  local sharedKind = FieldEffectAssetCache.hoOhCinematicKind(shot)
  PART_SPECS[sharedKind] = { shot = shot }
  FIELD_EFFECT_INVENTORY[#FIELD_EFFECT_INVENTORY + 1] = {
    key = sharedKind,
    entryKind = "cinematic",
    validator = validHoOhSharedPart(shot),
    part = true,
  }
  for variant = 0, HOOH_VARIANT_COUNT - 1 do
    local overlayKind = FieldEffectAssetCache.hoOhCinematicKind(shot, variant)
    PART_SPECS[overlayKind] = { shot = shot, variant = variant }
    FIELD_EFFECT_INVENTORY[#FIELD_EFFECT_INVENTORY + 1] = {
      key = overlayKind,
      entryKind = "cinematic",
      validator = validHoOhOverlayPart(shot, variant),
      part = true,
    }
  end
end

-- True for a cinematic part kind (a shot's shared part or one variant overlay).
---@param kind string
---@return boolean
function FieldEffectAssetCache.isPartKind(kind)
  return PART_SPECS[kind] ~= nil
end

-- True for a published effect that carries no model descriptor of its own (a
-- prepared screen overlay the field paints directly). The publisher validates
-- those through their inventory record instead of the model path.
---@param kind string
---@return boolean
function FieldEffectAssetCache.isModellessKind(kind)
  for _, spec in ipairs(FIELD_EFFECT_INVENTORY) do
    if spec.key == kind then
      return spec.entryKind == "overlay" or spec.entryKind == "montage"
    end
  end
  return false
end

function FieldEffectAssetCache.indexPath()
  return INDEX
end

-- The compiler and reader share this fixed inventory so their index contract
-- cannot drift as effects are added or retired.
function FieldEffectAssetCache.newIndex()
  local effects = {}
  for _, spec in ipairs(FIELD_EFFECT_INVENTORY) do
    effects[spec.key] = {
      kind = spec.entryKind,
      definition = spec.key,
      path = FieldEffectAssetCache.definitionPath(spec.key),
    }
  end
  return { schema = Contract.fieldEffects.indexSchema, effects = effects }
end

function FieldEffectAssetCache.definitionPath(kind)
  assert(type(kind) == "string" and kind ~= "", "field-effect kind required")
  return DIR .. "/" .. kind .. ".lua"
end
function FieldEffectAssetCache.markerPath()
  return MARKER
end

---@param cacheFs CacheFs
---@param kind string
---@return table<string, unknown> definition
local function requireDefinition(cacheFs, kind)
  local definition, err = cacheFs:loadLua(FieldEffectAssetCache.definitionPath(kind))
  assert(definition ~= nil, "field-effect definition is missing from the cache: " .. kind .. " " .. tostring(err))
  return definition
end

-- The Ho-Oh core: the non-cinematic models, the leaf overlay and the clip summary.
---@param cacheFs CacheFs
---@return table<string, unknown> core
function FieldEffectAssetCache.loadHoOhCore(cacheFs)
  return requireDefinition(cacheFs, "ho_oh_appearance")
end

-- One cinematic shot's variant as the full model descriptor it was published
-- from (shared part merged with the variant's overlay).
---@param cacheFs CacheFs
---@param shot string "first" or "second"
---@param variant integer 0..2
---@return table<string, unknown> descriptor
function FieldEffectAssetCache.loadHoOhCinematic(cacheFs, shot, variant)
  assert(variant ~= nil, "a cinematic variant is required")
  local sharedKind = FieldEffectAssetCache.hoOhCinematicKind(shot)
  local overlayKind = FieldEffectAssetCache.hoOhCinematicKind(shot, variant)
  return HoOhCinematicParts.merge(requireDefinition(cacheFs, sharedKind), requireDefinition(cacheFs, overlayKind))
end

-- The full model descriptors one definition carries, for validation and
-- referenced-asset checks: a shared cinematic part carries none, an overlay
-- is merged with its shared part (found through `definitionOf(kind)`), and
-- every other definition names its own `models` or `model`.
---@param kind string
---@param definition table<string, unknown>
---@param definitionOf fun(kind: string): table<string, unknown>
---@return table<string, unknown>[] descriptors
function FieldEffectAssetCache.modelDescriptors(kind, definition, definitionOf)
  local part = PART_SPECS[kind]
  if part == nil then
    if definition.parts ~= nil then
      local descriptors = {}
      for _, scenePart in ipairs(definition.parts) do
        descriptors[#descriptors + 1] = scenePart.model
      end
      return descriptors
    end
    return definition.models or { definition.model }
  end
  if part.variant == nil then
    return {}
  end
  return { HoOhCinematicParts.merge(definitionOf(FieldEffectAssetCache.hoOhCinematicKind(part.shot)), definition) }
end
function FieldEffectAssetCache.geometryPath(sha1)
  return ASSET_DIR .. "/geometry/" .. sha1 .. ".g4gx"
end
function FieldEffectAssetCache.texturePath(sha1)
  return ASSET_DIR .. "/textures/" .. sha1 .. ".g4tx"
end
-- Retained 2D effect images (rasterized cinematic layers) keep the canonical
-- G4IM contract beside the 3D texture banks.
function FieldEffectAssetCache.imagePath(sha1)
  return ASSET_DIR .. "/textures/" .. sha1 .. ".g4im"
end

-- Repoint one compiled model descriptor's content-addressed assets at this
-- family's published paths. Compilers that decode models from a map archive
-- hand over descriptors whose paths name another family's asset root; the
-- bundle owns its own copies, so the referenced digest is the only part kept.
---@param descriptor table<string, unknown>
function FieldEffectAssetCache.rewriteModelPaths(descriptor)
  local batches = descriptor.kind == "static" and descriptor.batches or assert(descriptor.dynamic).batches
  for _, batch in ipairs(batches) do
    batch.geometry = ModelAsset.retargetGeometry(batch.geometry, FieldEffectAssetCache.geometryPath)
  end
  for _, material in ipairs(descriptor.materials) do
    if material.texture then
      material.texture = ModelAsset.retargetTexture(material.texture, FieldEffectAssetCache.texturePath)
    end
    for _, variant in ipairs(material.variants or {}) do
      if variant.texture then
        variant.texture = ModelAsset.retargetTexture(variant.texture, FieldEffectAssetCache.texturePath)
      end
    end
  end
end
function FieldEffectAssetCache.marker(romSha1, depHash)
  return string.format("%s:%s:%s", FieldEffectAssetCache.FORMAT, romSha1, depHash)
end

function FieldEffectAssetCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or expectedMarker:sub(1, #MARKER_PREFIX) ~= MARKER_PREFIX then
    return false
  end
  if cacheFs:read(MARKER) ~= expectedMarker then
    return false
  end
  local loaded, index = pcall(cacheFs.loadLua, cacheFs, INDEX)
  if not loaded or type(index) ~= "table" or index.schema ~= Contract.fieldEffects.indexSchema then
    return false
  end
  if type(index.effects) ~= "table" then
    return false
  end
  local effectCount = 0
  for _ in pairs(index.effects) do
    effectCount = effectCount + 1
  end
  if effectCount ~= #FIELD_EFFECT_INVENTORY then
    return false
  end
  local core ---@type table?
  local sharedParts = {} ---@type table<string, table>
  for _, spec in ipairs(FIELD_EFFECT_INVENTORY) do
    local kind = spec.key
    local entry = index.effects and index.effects[kind]

    if
      type(entry) ~= "table"
      or entry.kind ~= spec.entryKind
      or entry.definition ~= kind
      or entry.path ~= FieldEffectAssetCache.definitionPath(kind)
    then
      return false
    end
    local definitionLoaded, definition = pcall(cacheFs.loadLua, cacheFs, entry.path)
    if not definitionLoaded or type(definition) ~= "table" then
      return false
    end
    if
      (
        spec.entryKind == "reaction"
        or spec.entryKind == "cinematic"
        or spec.entryKind == "scene"
        or spec.entryKind == "script_move_effects"
      ) and not spec.validator(definition, kind)
    then
      return false
    end
    local descriptors
    if spec.entryKind == "overlay" then
      -- A prepared overlay carries no model: its inventory record is its whole
      -- contract, and its texture already travels in the effect bundle.
      if not spec.validator(definition) then
        return false
      end
      descriptors = {}
    elseif spec.entryKind == "montage" then
      -- The montage publishes prepared images instead of models: every layer
      -- and the sprite are part of the effect bundle's own texture root.
      if not spec.validator(definition, kind) then
        return false
      end
      for _, layer in pairs(definition.layers) do
        if not cacheFs:exists(layer.path) then
          return false
        end
      end
      if not cacheFs:exists(definition.sprite.path) then
        return false
      end
      descriptors = {}
    elseif spec.part then
      -- Shared parts precede their overlays in the inventory, so they are loaded already.
      local assembled, result = pcall(FieldEffectAssetCache.modelDescriptors, kind, definition, function(partKind)
        return sharedParts[PART_SPECS[partKind].shot]
      end)
      if not assembled then
        return false
      end
      descriptors = result
    else
      descriptors = FieldEffectAssetCache.modelDescriptors(kind, definition, function(partKind)
        return sharedParts[PART_SPECS[partKind].shot]
      end)
      if
        kind ~= "follower_transition"
        and kind ~= "pokemon_center_heal"
        and kind ~= "hall_of_fame_machine"
        and kind ~= "ho_oh_appearance"
        and kind ~= "lugia_appearance"
        and kind ~= "script_move_effects"
        and definition.models ~= nil
      then
        return false
      end
      local descriptorCount = 0
      for _ in ipairs(descriptors) do
        descriptorCount = descriptorCount + 1
      end
      if descriptorCount == 0 then
        return false
      end
    end
    if kind == "ho_oh_appearance" then
      core = definition
    end
    local part = PART_SPECS[kind]
    if part ~= nil and part.variant == nil then
      sharedParts[part.shot] = definition
    end
    for _, descriptor in ipairs(descriptors) do
      local valid, err = pcall(ModelAsset.validate, descriptor)
      if not valid then
        return false, err
      end
      local referenced, paths = pcall(ModelAsset.referencedPaths, descriptor)
      if not referenced then
        return false, paths
      end
      for _, path in ipairs(paths) do
        if not cacheFs:exists(path) then
          return false
        end
      end
    end
    if kind == "lance_departure" then
      for _, sequence in ipairs({ 1, 3 }) do
        local record = type(definition.trainerSequences) == "table" and definition.trainerSequences[sequence]
        if type(record) ~= "table" or type(record.frames) ~= "table" or #record.frames == 0 then
          return false
        end
        for _, frame in ipairs(record.frames) do
          if type(frame) ~= "table" or not cacheFs:exists(frame.path) then
            return false
          end
        end
      end
      if not cacheFs:exists(definition.flyer.path) then
        return false
      end
      for _, gender in ipairs({ "male", "female" }) do
        local trainer = definition.flyCutIn.trainers[gender]
        for _, sequence in ipairs({ 1, 3, 6 }) do
          local record = trainer.sequences[sequence]
          for _, frame in ipairs(record.frames) do
            if not cacheFs:exists(frame.path) then
              return false
            end
          end
        end
      end
      if not cacheFs:exists(definition.flyCutIn.flyer.path) then
        return false
      end
    end
    if kind == "ho_oh_appearance" and definition.leaves ~= nil then
      for _, layer in pairs(definition.leaves) do
        for _, frame in ipairs(layer.frames) do
          if not cacheFs:exists(frame.path) then
            return false
          end
        end
      end
    end
    if spec.entryKind ~= "reaction" and not spec.validator(definition, kind) then
      return false
    end
  end
  -- The core's clip summary names each shot's length: the longest clip of the
  -- shared part, for every variant.
  for _, shot in ipairs(HOOH_SHOTS) do
    local longest = 0
    for _, clip in ipairs(sharedParts[shot].animations) do
      longest = math.max(longest, clip.frameCount)
    end
    for variant = 1, HOOH_VARIANT_COUNT do
      if core.clips.cinematic[shot][variant] ~= longest then
        return false
      end
    end
  end
  return true
end

return FieldEffectAssetCache
