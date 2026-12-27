-- Leaf names for the ProductionPlan registries (single generation site).

local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local FieldEffects = require("romdump.src.config.FieldEffects")

local HgssArchives = require("romdump.src.config.HgssArchives")

local function effectKeyBinding(path, key, suffix)
  local ending = key .. suffix
  assert(path:sub(-#ending) == ending, "FieldEffectAssetCache output path has an unexpected key suffix")
  return { kind = "key", directory = path:sub(1, #path - #ending), suffix = suffix }
end

-- Leaf names for the ProductionPlan registries (single generation site).
local function fieldEffectsLeafNames(versionId)
  local fxMontageFileIds = {}
  do
    local seen = {}
    for _, command in ipairs(FieldEffects.legendEffects.arceusTimeline) do
      if command[1] == 6 and not seen[command[3]] then
        seen[command[3]] = true
        fxMontageFileIds[#fxMontageFileIds + 1] = command[3]
      end
    end
    table.sort(fxMontageFileIds)
  end
  local names = {}
  local function add(name)
    names[#names + 1] = name
  end
  add("field-effects.model.warp-entrance")
  add("field-effects.model.surf-attachment")
  add("field-effects.model.flash-darkness")
  for _, rowKey in ipairs({ "tall_grass", "very_tall_grass", "trainer_reveal", "apricorn_regrowth" }) do
    add("field-effects.pattern." .. rowKey)
  end
  for _, move in ipairs(FieldEffects.scriptMoveEffects.order) do
    add("field-effects.script-move." .. move)
  end
  local transitionRow = FieldEffects.effects.follower_transition
  for _, memberId in ipairs(transitionRow.modelMembers) do
    if memberId == transitionRow.animatedModelMember then
      add("field-effects.transition-animated")
    else
      add("field-effects.transition-static-" .. memberId)
    end
  end
  for _, reaction in ipairs(FieldEffects.followerReactions) do
    add("field-effects.reaction." .. reaction.key)
  end
  for _, prop in ipairs(FieldEffects.mechanismPropModels) do
    add("field-effects.prop." .. prop.key)
  end
  add("field-effects.center-heal")
  add("field-effects.model.celebi")
  for index in ipairs(FieldEffects.legendEffects.lugia.models) do
    add("field-effects.lugia." .. (index - 1))
  end
  for _, model in ipairs(FieldEffects.legendEffects.hoOh.models) do
    add("field-effects.hooh." .. model.id)
  end
  for _, scene in ipairs(FieldEffects.legendEffects.hoOh.cinematicScenes) do
    for variant in ipairs(scene.modelMembers) do
      add(string.format("field-effects.hooh-cinematic.%s.%d", scene.scene, variant - 1))
    end
  end
  if versionId == "heartgold" then
    for _, layer in ipairs(FieldEffects.legendEffects.hoOh.leaf.layers) do
      for frameIndex in ipairs(layer.members) do
        add(string.format("field-effects.hooh-leaf.%s.%d", layer.name, frameIndex - 1))
      end
    end
  end
  for _, trap in ipairs(FieldEffects.hideoutTrapModels) do
    add("field-effects.trap." .. trap.key)
  end
  add("field-effects.alarm-overlay")
  for _, partKind in ipairs({
    "wingParts",
    "stageParts",
    "unownParts",
    "eggParts",
    "lighthouseParts",
    "fuchsiaWallParts",
    "viridianArrowParts",
  }) do
    for _, part in ipairs(FieldEffects.legendEffects[partKind]) do
      add("field-effects.legend." .. part.key)
    end
  end
  add("field-effects.lance-model")
  for _, sequenceId in ipairs(FieldEffects.lanceDeparture.trainerSequences) do
    add("field-effects.lance-trainer." .. sequenceId)
  end
  add("field-effects.lance-flyer")
  local flyGenders = {}
  for gender in pairs(FieldEffects.lanceDeparture.flyCutIn.trainers) do
    flyGenders[#flyGenders + 1] = gender
  end
  table.sort(flyGenders)
  for _, gender in ipairs(flyGenders) do
    for _, sequenceId in ipairs(FieldEffects.lanceDeparture.flyCutIn.trainerSequences) do
      add("field-effects.flycutin." .. gender .. "." .. sequenceId)
    end
  end
  add("field-effects.flycutin-flyer")
  for _, fileId in ipairs(fxMontageFileIds) do
    add("field-effects.montage-layer." .. fileId)
  end
  add("field-effects.montage-sprite")
  return names
end

-- Builds the field-effects emit.bundle finalize payload from the adopted
-- leaves: definitions from descriptors plus config, and the cache index.
-- Model descriptors that pass through unchanged are leaf references; the
-- builder reads only the clip facts it checks, and a descriptor it edits is
-- fetched inline. `versionId` gates the heartgold-only Ho-Oh variants.
local function buildFieldEffectsFinalize(leaves, versionId)
  local ModelAsset = require("libs.assets.src.model.ModelAsset")
  local HoOhCinematicParts = require("libs.assets.src.field.HoOhCinematicParts")
  local MapUnits = require("romdump.src.build.recipes.support.MapUnits")
  local references = {}
  local function addReference(path)
    if path ~= nil then
      references[#references + 1] = path
    end
  end
  -- A model leaf publishes its geometry and texture assets, listed by the
  -- leaf; its descriptor is read inline only where the bundle edits it.
  local function modelLeaf(leafName)
    for _, key in ipairs({ "geometryPaths", "texturePaths" }) do
      for _, path in
        ipairs(assert(leaves.field(leafName, { key }), "field-effects leaf has no " .. key .. ": " .. leafName))
      do
        addReference(path)
      end
    end
    return leafName
  end
  local function descriptorLeaf(leafName)
    return leaves.leaf(modelLeaf(leafName), { "descriptor" })
  end
  local function inlineDescriptor(leafName)
    return assert(
      leaves.field(modelLeaf(leafName), { "descriptor" }),
      "field-effects leaf has no descriptor: " .. leafName
    )
  end
  -- Clip id and frame count pairs of a model leaf's descriptor, read one
  -- scalar at a time so the animation data stays native.
  local function clipsOf(leafName)
    local clips = {}
    while true do
      local index = #clips + 1
      local frameCount = leaves.field(leafName, { "descriptor", "animations", index, "frameCount" })
      if frameCount == nil then
        return clips
      end
      clips[index] =
        { id = leaves.field(leafName, { "descriptor", "animations", index, "id" }), frameCount = frameCount }
    end
  end
  -- An image leaf is small: fetched whole, its asset paths listed.
  local function imageLeaf(leafName)
    local leaf = assert(leaves.field(leafName, {}), "field-effects finalize needs adopted results for " .. leafName)
    addReference(leaf.path)
    for _, frame in ipairs(leaf.frames or {}) do
      addReference(frame.path)
    end
    return leaf
  end
  local function copyTable(source)
    local copy = {}
    for key, value in pairs(source) do
      copy[key] = value
    end
    return copy
  end
  local function withKey(descriptor, key)
    local copy = copyTable(descriptor)
    copy.key = key
    return copy
  end
  local effects = {}
  -- Static and pattern singles.
  for _, rowKey in ipairs({ "warp_entrance", "surf_attachment", "flash_darkness" }) do
    local leafName = ({
      warp_entrance = "field-effects.model.warp-entrance",
      surf_attachment = "field-effects.model.surf-attachment",
      flash_darkness = "field-effects.model.flash-darkness",
    })[rowKey]
    effects[rowKey] = { model = descriptorLeaf(leafName) }
  end
  effects.warp_entrance.lifetime = 1
  do
    local presentation = FieldEffects.effects.surf_attachment.presentation
    effects.surf_attachment.presentation = {
      initialPlayerOffset = copyTable(presentation.initialPlayerOffset),
      oscillator = copyTable(presentation.oscillator),
      playerBaseOffset = copyTable(presentation.playerBaseOffset),
      attachmentBaseOffset = copyTable(presentation.attachmentBaseOffset),
      yawDegrees = copyTable(presentation.yawDegrees),
    }
  end
  for _, rowKey in ipairs({ "tall_grass", "very_tall_grass", "trainer_reveal", "apricorn_regrowth" }) do
    local row = FieldEffects.effects[rowKey]
    local lifecycle = { mode = row.lifecycle.mode }
    if row.lifecycle.holdFrame ~= nil then
      lifecycle.holdFrame = row.lifecycle.holdFrame
    end
    if row.lifecycle.frameCount ~= nil then
      lifecycle.frameCount = row.lifecycle.frameCount
    end
    effects[rowKey] = {
      model = descriptorLeaf("field-effects.pattern." .. rowKey),
      lifecycle = lifecycle,
      placementOffset = copyTable(row.placementOffset),
    }
  end
  -- Script-move effects with the duration-preservation assert.
  do
    local models, modelByMove = {}, {}
    for _, move in ipairs(FieldEffects.scriptMoveEffects.order) do
      local selection = FieldEffects.scriptMoveEffects.models[move]
      local leafName = "field-effects.script-move." .. move
      local descriptor = descriptorLeaf(leafName)
      local sourceFrames, boundFrames = 0, 0
      for _, clip in ipairs(clipsOf(leafName)) do
        sourceFrames = math.max(sourceFrames, clip.frameCount)
        boundFrames = math.max(boundFrames, clip.frameCount)
      end
      for _, dropped in ipairs(leaves.field(leafName, { "droppedClips" }) or {}) do
        sourceFrames = math.max(sourceFrames, dropped.frameCount)
      end
      assert(
        #selection.animationMembers == 0 or boundFrames == sourceFrames,
        "script-move clips change the source completion duration: " .. move
      )
      local modelKey = "field-effect:script-move:" .. move
      assert(
        leaves.field(leafName, { "descriptor", "key" }) == modelKey,
        "script-move descriptor key disagrees: " .. move
      )
      models[#models + 1] = descriptor
      modelByMove[move] = modelKey
    end
    modelByMove.rock_debris = modelByMove.rock_smash
    effects.script_move_effects = { models = models, modelByMove = modelByMove }
  end
  -- Follower transition.
  do
    local row = FieldEffects.effects.follower_transition
    local models = {}
    local animatedDescriptor, animatedClipFrames = nil, nil
    for _, memberId in ipairs(row.modelMembers) do
      local leafName = memberId == row.animatedModelMember and "field-effects.transition-animated"
        or "field-effects.transition-static-" .. memberId
      local descriptor = withKey(
        inlineDescriptor(leafName),
        "follower-transition-" .. assert(leaves.field(leafName, { "modelName" }), "transition leaf has no model name")
      )
      models[#models + 1] = descriptor
      if memberId == row.animatedModelMember then
        animatedDescriptor = descriptor
        animatedClipFrames = assert(descriptor.animations[1]).frameCount
      end
    end
    local offsetX, offsetY, offsetZ =
      MapUnits.toTiles(row.placementOffset.x, row.placementOffset.y, row.placementOffset.z)
    effects.follower_transition = {
      models = models,
      lifecycle = {
        mode = "once",
        frameCount = animatedClipFrames,
        preludeTicks = row.lifecycle.preludeTicks,
      },
      placementOffset = { x = offsetX, y = offsetY, z = offsetZ },
    }
    assert(animatedDescriptor ~= nil, "follower transition animated model is missing")
  end
  -- Follower reactions.
  for _, reaction in ipairs(FieldEffects.followerReactions) do
    local leafName = "field-effects.reaction." .. reaction.key
    effects[reaction.key] = {
      definition = reaction.key,
      model = descriptorLeaf(leafName),
      lifecycle = { mode = "once", frameCount = assert(clipsOf(leafName)[1]).frameCount },
    }
  end
  -- Mechanism props and the Hall of Fame machine.
  local mechanismDescriptors = {}
  for _, prop in ipairs(FieldEffects.mechanismPropModels) do
    local selection = assert(
      leaves.field("field-effects.prop." .. prop.key, { "selections", 1 }),
      "mechanism leaf has no selection: " .. prop.key
    )
    mechanismDescriptors[prop.key] = selection.descriptor
    effects[prop.key] = { model = selection.descriptor }
    for _, path in ipairs(ModelAsset.referencedPaths(selection.descriptor)) do
      addReference(path)
    end
  end
  do
    local source = FieldEffects.hallOfFame
    local ball = assert(mechanismDescriptors[source.ballModelKey], "Hall of Fame ball mechanism model is missing")
    local ballClip = assert(ball.animations and ball.animations[1], "Hall of Fame ball clip is missing")
    local positions = {}
    for index, point in ipairs(source.ballPositionsFx32) do
      local x, y, z = MapUnits.toTiles(point.x / 0x1000, point.y / 0x1000, point.z / 0x1000)
      positions[index] = { role = point.role, offset = { x = x, y = y, z = z } }
    end
    assert(#positions == 6, "Hall of Fame source must define six ball positions")
    effects.hall_of_fame_machine = {
      machineModelMemberId = source.machineModelMemberId,
      models = { ball },
      ballAnimation = ballClip.name,
      ballAnimationFrameCount = ballClip.frameCount,
      ballPositions = positions,
      spawnIntervalSourceFrames = source.spawnIntervalSourceFrames,
      placementSound = source.placementSound,
    }
  end
  -- Pokemon center heal.
  do
    local source = FieldEffects.effects.pokemon_center_heal
    local leaf = assert(leaves.field("field-effects.center-heal", {}), "center-heal leaf is not adopted")
    local byMember = {}
    for _, selection in ipairs(leaf.selections) do
      byMember[selection.modelMemberId] = selection
    end
    local anchor = assert(byMember[source.anchorModelMemberId], "center-heal anchor selection is missing")
    local machine = assert(byMember[source.machineModelMemberId], "center-heal machine selection is missing")
    local ball = assert(byMember[source.ballModelMemberId], "center-heal ball selection is missing")
    local function clipFrames(selection)
      local byName = {}
      for _, clip in ipairs(selection.clipFrameCounts or {}) do
        byName[clip.name] = clip.frameCount
      end
      return byName
    end
    local machineFrames = clipFrames(machine)
    local ballFrames = clipFrames(ball)
    local positions = {}
    for index, point in ipairs(source.ballPositionsFx32) do
      local x, y, z = MapUnits.toTiles(point.x / 0x1000, point.y / 0x1000, point.z / 0x1000)
      positions[index] = { role = point.role, offset = { x = x, y = y, z = z } }
    end
    assert(#positions == 6, "center-healing source must define six ball positions")
    effects.pokemon_center_heal = {
      models = { ball.descriptor },
      anchorModelKey = anchor.identityKey,
      machineModelKey = machine.identityKey,
      machineAnimation = "moniter_mb",
      machineAnimationFrameCount = assert(
        machineFrames["moniter_mb"],
        "center-healing model is missing its source animation"
      ),
      ballAnimation = "pc_mb",
      ballPositions = positions,
      spawnIntervalSourceFrames = source.spawnIntervalSourceFrames,
      placementSound = source.placementSound,
      fanfare = source.fanfare,
    }
    assert(ballFrames["pc_mb"] ~= nil, "center-healing model is missing its source animation")
    for _, path in ipairs(ModelAsset.referencedPaths(ball.descriptor)) do
      addReference(path)
    end
  end
  -- Hideout traps (clip-name disambiguation) and alarm overlay.
  for _, trap in ipairs(FieldEffects.hideoutTrapModels) do
    local descriptor = copyTable(inlineDescriptor("field-effects.trap." .. trap.key))
    local animations = {}
    local seen = {}
    for _, clip in ipairs(descriptor.animations or {}) do
      local copy = copyTable(clip)
      if seen[copy.name] ~= nil then
        copy.name = copy.name .. "." .. copy.kind
      end
      seen[copy.name] = true
      animations[#animations + 1] = copy
    end
    descriptor.animations = animations
    effects[trap.key] = { model = descriptor }
  end
  do
    local leaf = imageLeaf("field-effects.alarm-overlay")
    effects[FieldEffects.hideoutAlarmOverlay.key] = {
      overlay = { texture = leaf.path, width = leaf.width, height = leaf.height },
    }
  end
  -- Legendary scenes.
  local function fxAnimationKind(format)
    if format == "NSBCA" then
      return "trs"
    elseif format == "NSBMA" then
      return "color"
    elseif format == "NSBTP" then
      return "pattern"
    end
    return "texsrt"
  end
  local fxSceneKinds = {
    wingParts = "legend_wing",
    stageParts = "sinjoh_stage",
    unownParts = "sinjoh_unown",
    eggParts = "sinjoh_egg",
    lighthouseParts = "lighthouse_beam",
    fuchsiaWallParts = "fuchsia_wall",
    viridianArrowParts = "viridian_arrow",
  }
  for _, partKind in ipairs({
    "wingParts",
    "stageParts",
    "unownParts",
    "eggParts",
    "lighthouseParts",
    "fuchsiaWallParts",
    "viridianArrowParts",
  }) do
    local definitionParts = {}
    for _, part in ipairs(FieldEffects.legendEffects[partKind]) do
      local leafName = "field-effects.legend." .. part.key
      local descriptor = descriptorLeaf(leafName)
      local droppedIds = {}
      for _, dropped in ipairs(leaves.field(leafName, { "droppedClips" }) or {}) do
        droppedIds[dropped.id] = true
      end
      local clipById = {}
      for _, clip in ipairs(clipsOf(leafName)) do
        clipById[clip.id] = clip
      end
      local clips = {}
      for _, phase in ipairs(part.phases) do
        local ids, frames, frameCounts = {}, 0, {}
        for _, anim in ipairs(phase.anims) do
          local clipId = phase.role .. "." .. fxAnimationKind(anim.format)
          if not droppedIds[clipId] then
            ids[#ids + 1] = clipId
            local clip = assert(clipById[clipId], "legend scene phase clip is missing: " .. clipId)
            frames = math.max(frames, clip.frameCount)
            frameCounts[clipId] = clip.frameCount
          end
        end
        assert(frames > 0, "legend scene phase has no source clip: " .. part.key .. "/" .. phase.role)
        clips[phase.role] = { ids = ids, frames = frames, frameCounts = frameCounts }
      end
      definitionParts[#definitionParts + 1] = { model = descriptor, clips = clips }
    end
    local definition = { parts = definitionParts }
    if partKind == "wingParts" then
      definition.sound = FieldEffects.legendEffects.wingSound
    end
    effects[fxSceneKinds[partKind]] = definition
  end
  -- Lance departure.
  do
    local lance = FieldEffects.lanceDeparture
    local function framesOf(leafName)
      local leaf = imageLeaf(leafName)
      local frames = {}
      for index, frame in ipairs(leaf.frames) do
        frames[index] = {
          path = frame.path,
          width = frame.width,
          height = frame.height,
          offsetX = frame.originX,
          offsetY = frame.originY,
          duration = frame.duration,
        }
      end
      return frames
    end
    local function sequenceOf(leafName)
      local leaf = imageLeaf(leafName)
      return {
        frames = framesOf(leafName),
        playMode = leaf.playMode,
        loopStartFrameIdx = leaf.loopStartFrameIdx,
      }
    end
    local function stillOf(leafName)
      local leaf = imageLeaf(leafName)
      return {
        path = leaf.path,
        width = leaf.width,
        height = leaf.height,
        offsetX = leaf.originX,
        offsetY = leaf.originY,
      }
    end
    local trainerSequences = {}
    for _, sequenceId in ipairs(lance.trainerSequences) do
      trainerSequences[sequenceId] = sequenceOf("field-effects.lance-trainer." .. sequenceId)
    end
    local trainers = {}
    for gender in pairs(lance.flyCutIn.trainers) do
      local sequences = {}
      for _, sequenceId in ipairs(lance.flyCutIn.trainerSequences) do
        sequences[sequenceId] = sequenceOf("field-effects.flycutin." .. gender .. "." .. sequenceId)
      end
      trainers[gender] = { sequences = sequences }
    end
    local clipIds = {}
    for _, animation in ipairs(lance.model.animations) do
      clipIds[#clipIds + 1] = animation.id
    end
    effects.lance_departure = {
      model = descriptorLeaf("field-effects.lance-model"),
      clipIds = clipIds,
      trainerSequences = trainerSequences,
      flyer = stillOf("field-effects.lance-flyer"),
      flyCutIn = { trainers = trainers, flyer = stillOf("field-effects.flycutin-flyer") },
    }
  end
  -- Celebi and Lugia.
  effects.celebi_time_travel = { model = descriptorLeaf("field-effects.model.celebi") }
  do
    local models = {}
    for index, model in ipairs(FieldEffects.legendEffects.lugia.models) do
      local leafName = "field-effects.lugia." .. (index - 1)
      local descriptor
      if not model.noMaterialColors then
        descriptor = descriptorLeaf(leafName)
      else
        descriptor = inlineDescriptor(leafName)
        local materials = {}
        for materialIndex, material in ipairs(descriptor.materials or {}) do
          local copy = copyTable(material)
          copy.baseColor = { r = 255, g = 255, b = 255, a = 255 }
          copy.diffuse = { r = 255, g = 255, b = 255, a = 255 }
          copy.colors = {
            diffuse = { r = 255, g = 255, b = 255 },
            ambient = { r = 255, g = 255, b = 255 },
            specular = { r = 255, g = 255, b = 255 },
            emission = { r = 255, g = 255, b = 255 },
          }
          materials[materialIndex] = copy
        end
        descriptor = copyTable(descriptor)
        descriptor.materials = materials
      end
      models[#models + 1] = descriptor
    end
    effects.lugia_appearance = { models = models }
  end
  -- Ho-Oh appearance: core, leaves and cinematic split parts.
  do
    local coreModels, frames = {}, {}
    for _, model in ipairs(FieldEffects.legendEffects.hoOh.models) do
      local leafName = "field-effects.hooh." .. model.id
      coreModels[#coreModels + 1] = descriptorLeaf(leafName)
      for _, clip in ipairs(clipsOf(leafName)) do
        frames[clip.id] = clip.frameCount
      end
    end
    local leafOverlays
    if versionId == "heartgold" then
      leafOverlays = {}
      for _, layer in ipairs(FieldEffects.legendEffects.hoOh.leaf.layers) do
        local layerFrames = {}
        for frameIndex in ipairs(layer.members) do
          local leaf = imageLeaf(string.format("field-effects.hooh-leaf.%s.%d", layer.name, frameIndex - 1))
          layerFrames[frameIndex] = { path = leaf.path, width = leaf.width, height = leaf.height }
        end
        leafOverlays[layer.name] = { frames = layerFrames }
      end
    end
    local cinematic = {}
    for _, scene in ipairs(FieldEffects.legendEffects.hoOh.cinematicScenes) do
      local variantModels = {}
      for variant in ipairs(scene.modelMembers) do
        variantModels[variant] =
          inlineDescriptor(string.format("field-effects.hooh-cinematic.%s.%d", scene.scene, variant - 1))
      end
      local shared, overlays = HoOhCinematicParts.split(scene.scene, variantModels)
      effects[FieldEffectAssetCache.hoOhCinematicKind(scene.scene)] = shared
      local longest = 0
      for _, clip in ipairs(shared.animations or {}) do
        longest = math.max(longest, clip.frameCount)
      end
      cinematic[scene.scene] = {}
      for variant, overlay in ipairs(overlays) do
        effects[FieldEffectAssetCache.hoOhCinematicKind(scene.scene, variant - 1)] = overlay
        cinematic[scene.scene][variant] = longest
      end
    end
    effects.ho_oh_appearance = {
      models = coreModels,
      leaves = leafOverlays,
      clips = { frames = frames, cinematic = cinematic },
    }
  end
  -- Arceus montage.
  do
    local montage = FieldEffects.legendEffects.montage
    local layers = {}
    local seen = {}
    local fileIds = {}
    for _, command in ipairs(FieldEffects.legendEffects.arceusTimeline) do
      if command[1] == 6 and not seen[command[3]] then
        seen[command[3]] = true
        fileIds[#fileIds + 1] = command[3]
      end
    end
    table.sort(fileIds)
    for _, fileId in ipairs(fileIds) do
      local leaf = imageLeaf("field-effects.montage-layer." .. fileId)
      layers[fileId] = { path = leaf.path, width = leaf.width, height = leaf.height }
    end
    local spriteLeaf = imageLeaf("field-effects.montage-sprite")
    local spriteFrame = assert(spriteLeaf.frames[1], "montage sprite frame is missing")
    effects.arceus_cinematic = {
      timeline = FieldEffects.legendEffects.arceusTimeline,
      bgm = FieldEffects.legendEffects.arceusBgm,
      layers = layers,
      sprite = { path = spriteFrame.path, width = spriteFrame.width, height = spriteFrame.height },
    }
    assert(montage.spriteCharMemberId ~= nil, "montage sprite selection is missing")
  end
  -- Definition closure + descriptor validation (writer-side checks).
  local index = FieldEffectAssetCache.newIndex()
  local function definitionOf(kind)
    return assert(effects[kind], "field-effects part definition is missing: " .. kind)
  end
  for kind in pairs(index.effects) do
    local definition = assert(effects[kind], "field-effects definition is missing: " .. kind)
    local descriptors = FieldEffectAssetCache.modelDescriptors(kind, definition, definitionOf)
    assert(
      #descriptors >= 1 or FieldEffectAssetCache.isPartKind(kind) or FieldEffectAssetCache.isModellessKind(kind),
      "field-effect definition carries no model: " .. kind
    )
  end
  local records = {
    { role = "index", kind = "lua", value = index },
  }
  for kind, definition in pairs(effects) do
    records[#records + 1] = { role = kind, kind = "lua", value = definition }
  end
  local seenReferences = {}
  local sortedReferences = {}
  for _, path in ipairs(references) do
    if not seenReferences[path] then
      seenReferences[path] = true
      sortedReferences[#sortedReferences + 1] = path
    end
  end
  table.sort(sortedReferences)
  return { records = records, references = sortedReferences }
end

local function families(version, ctx)
  local sources = ctx.sources
  local mechanismMaps = ctx.mechanismMaps
  local effect_hash_key = ctx.effect_hash_key
  -- Field-effects recipe: one native leaf per selected model, pattern,
  -- building and sprite render; the emit.bundle root finalizes every
  -- inventory definition and the index in Lua (buildFieldEffectsFinalize). Selections, placement, lifecycle
  -- scalars and clip identities come from the FieldEffects config
  -- owner; native leaves only decode/compile/render.
  local fxStaticAlias = FieldEffects.archive.alias
  local fxDemoAlias = FieldEffects.legendEffects.hoOh.archive
  local fxHoOhCinematicAlias = FieldEffects.legendEffects.hoOh.cinematicArchive
  local fxLugiaCinematicAlias = FieldEffects.legendEffects.lugia.cinematicArchive
  local fxLanceSpriteAlias = FieldEffects.lanceDeparture.spriteArchive
  local fxMontageAlias = "NARC_a_2_4_5"
  local fxGeometryBank = effectKeyBinding(FieldEffectAssetCache.geometryPath(effect_hash_key), effect_hash_key, ".g4gx")
  local fxTextureBank = effectKeyBinding(FieldEffectAssetCache.texturePath(effect_hash_key), effect_hash_key, ".g4tx")
  local function fxArchivePath(alias)
    return HgssArchives.resolve(alias, version.id).path
  end
  local function fxMember(alias, memberId)
    return { kind = "narc_member", path = fxArchivePath(alias), memberId = memberId, lz10 = "auto" }
  end
  -- Model/clip members keep their stored envelope: the g3d.model
  -- compressed flag owns LZ11 decoding, so resolution must not unwrap.
  local function fxModelMember(alias, memberId)
    return { kind = "narc_member", path = fxArchivePath(alias), memberId = memberId, lz10 = false }
  end
  local function fxSha1Image()
    return {
      kind = "sha1_file",
      directory = "assets/generated/field/effects/textures/",
      suffix = ".g4im",
    }
  end
  local function fxAnimationKind(format)
    if format == "NSBCA" then
      return "joint", "trs"
    elseif format == "NSBMA" then
      return "material", "color"
    elseif format == "NSBTP" then
      return "material", "pattern"
    end
    assert(format == "NSBTA", "unknown field-effect animation format")
    return "material", "texsrt"
  end
  local function fxLegendClip(archiveAlias, animation)
    return {
      id = animation.id,
      semanticName = animation.id,
      source = fxModelMember(archiveAlias, animation.memberId),
      nameFromSource = true,
      stripSource = true,
    }
  end
  local fieldEffectsRecipe = {}
  local function addFieldEffects(family)
    fieldEffectsRecipe[#fieldEffectsRecipe + 1] = family
  end
  local function fxModelLeaf(name, archiveAlias, memberId, key, clips, opts)
    opts = opts or {}
    local parameters = {
      key = key,
      archiveAlias = archiveAlias,
      memberId = memberId,
      clips = clips or {},
    }
    if opts.static then
      parameters.static = true
    end
    if opts.compressed then
      parameters.compressed = true
    end
    addFieldEffects({
      name = name,
      operation = "nitro.g3d.model",
      sources = { model = fxModelMember(archiveAlias, memberId) },
      parameters = parameters,
      outputs = { geometryBanks = fxGeometryBank, textureBanks = fxTextureBank },
      size = "heavy",
    })
  end
  local function fxLegendModelLeaf(name, archiveAlias, memberId, key, animations, compressed)
    local clips = {}
    for _, animation in ipairs(animations) do
      clips[#clips + 1] = fxLegendClip(archiveAlias, animation)
    end
    fxModelLeaf(name, archiveAlias, memberId, key, clips, { compressed = compressed })
  end
  -- Static singles and pattern singles from the effects rows.
  local fxStaticRows = {
    warp_entrance = { leaf = "field-effects.model.warp-entrance", key = "field-effect:warp-entrance" },
    surf_attachment = {
      leaf = "field-effects.model.surf-attachment",
      key = "field-effect:surf-attachment",
    },
    flash_darkness = {
      leaf = "field-effects.model.flash-darkness",
      key = "field-effect:flash-darkness",
    },
  }
  for _, rowKey in ipairs({ "warp_entrance", "surf_attachment", "flash_darkness" }) do
    local row = FieldEffects.effects[rowKey]
    local spec = fxStaticRows[rowKey]
    fxModelLeaf(spec.leaf, fxStaticAlias, row.modelMembers[1], spec.key, {}, { static = true })
  end
  local fxPatternRows = {
    tall_grass = { key = "field-effect:tall-grass" },
    very_tall_grass = { key = "field-effect:very-tall-grass" },
    trainer_reveal = { key = "field-effect:trainer-reveal" },
    apricorn_regrowth = { key = "field-effect:apricorn-regrowth" },
  }
  for _, rowKey in ipairs({ "tall_grass", "very_tall_grass", "trainer_reveal", "apricorn_regrowth" }) do
    local spec = fxPatternRows[rowKey]
    local row = FieldEffects.effects[rowKey]
    local parameters = {
      key = spec.key,
      archiveAlias = fxStaticAlias,
      memberId = row.modelMembers[1],
      materialIndex = 0,
      clipId = spec.key .. ":animation",
      clipName = "field-effect-pattern",
      clipSourceType = "field-effect",
      clipSourceFormat = "FIELD_EFFECT_PATTERN",
      clipSourceArchive = FieldEffects.animationArchive.alias,
    }
    if row.lifecycle.mode == "hold_until_owner_moves" then
      parameters.numFrameMode = "hold"
      parameters.holdFrame = row.lifecycle.holdFrame
    else
      parameters.numFrameMode = "fixed"
      parameters.numFrame = row.lifecycle.frameCount
    end
    if row.lifecycle.playSpeeds ~= nil then
      local playSpeeds = {}
      for _, speed in ipairs(row.lifecycle.playSpeeds) do
        playSpeeds[#playSpeeds + 1] = speed
      end
      parameters.playSpeeds = playSpeeds
      parameters.sequenceEnd = row.lifecycle.sequenceEnd
    end
    addFieldEffects({
      name = "field-effects.pattern." .. rowKey,
      operation = "nitro.g3d.pattern_model",
      sources = {
        model = fxMember(fxStaticAlias, row.modelMembers[1]),
        pattern = fxMember(FieldEffects.animationArchive.alias, row.animationMembers[1]),
      },
      parameters = parameters,
      outputs = { geometryBanks = fxGeometryBank, textureBanks = fxTextureBank },
      size = "heavy",
    })
  end
  -- Script-move models: trackless clips drop (duration preserved check
  -- happens in the finalize from the dropped-clip projection).
  for _, move in ipairs(FieldEffects.scriptMoveEffects.order) do
    local selection = FieldEffects.scriptMoveEffects.models[move]
    local archive = selection.archive or FieldEffects.scriptMoveEffects.archive
    local clips = {}
    for animationIndex, memberId in ipairs(selection.animationMembers) do
      local clipId = "script-move." .. move .. "." .. (animationIndex - 1)
      clips[#clips + 1] = {
        id = clipId,
        semanticName = clipId,
        source = fxMember(archive.alias, memberId),
        nameFromSource = true,
        stripSource = true,
        dropEmpty = true,
      }
    end
    fxModelLeaf(
      "field-effects.script-move." .. move,
      archive.alias,
      selection.modelMemberId,
      "field-effect:script-move:" .. move,
      clips
    )
  end
  -- Follower transition: static companion plus the animated model.
  do
    local row = FieldEffects.effects.follower_transition
    for _, memberId in ipairs(row.modelMembers) do
      if memberId == row.animatedModelMember then
        fxModelLeaf("field-effects.transition-animated", fxStaticAlias, memberId, "follower-transition", {
          {
            id = "follower-transition:animation",
            semanticName = "follower-transition:animation",
            source = fxMember(FieldEffects.animationArchive.alias, row.animationMembers[1]),
            nameFromSource = true,
            fullSource = true,
            sourceType = "field-effect",
            noSemanticNames = true,
          },
        })
      else
        fxModelLeaf(
          "field-effects.transition-static-" .. memberId,
          fxStaticAlias,
          memberId,
          "follower-transition",
          {},
          { static = true }
        )
      end
    end
  end
  -- Follower reactions: selector-pack pattern synthesis leaves.
  for _, reaction in ipairs(FieldEffects.followerReactions) do
    local base = FieldEffects.followerReactionBase
    addFieldEffects({
      name = "field-effects.reaction." .. reaction.key,
      operation = "nitro.g3d.pattern_model",
      sources = {
        model = fxMember(fxStaticAlias, base.modelMember),
        pattern = fxMember(fxStaticAlias, reaction.descriptorMember),
        basePattern = fxMember(fxStaticAlias, base.patternMember),
        texturePack = fxMember(fxStaticAlias, base.textureMember),
        selectorPack = fxMember(fxStaticAlias, reaction.textureMember),
      },
      parameters = {
        key = "field-effect:" .. reaction.key:gsub("_", "-"),
        archiveAlias = fxStaticAlias,
        memberId = base.modelMember,
        materialIndex = 0,
        clipId = reaction.key .. ":animation",
        clipName = "follower-reaction-pattern",
        clipSourceType = "field-effect",
        clipSourceFormat = "FIELD_EFFECT_PATTERN",
        clipSourceArchive = fxStaticAlias,
      },
      outputs = { geometryBanks = fxGeometryBank, textureBanks = fxTextureBank },
      size = "heavy",
    })
  end
  -- Building leaves: mechanism props and the center-heal trio.
  local function fxMapRecord(symbol)
    for _, record in ipairs(mechanismMaps) do
      if record.symbol == symbol then
        return record
      end
    end
    error("field-effects map record is absent: " .. symbol)
  end
  local function fxBuildingLeaf(name, mapSymbol, selections)
    addFieldEffects({
      name = name,
      operation = "hgss.building_model",
      sources = {
        mapMatrices = sources.mapMatrices,
        areaData = sources.areaData,
        landData = sources.landData,
        areaBuildConfig = sources.areaBuildConfig,
        buildingTextures = sources.buildingTextures,
        interiorBuildModels = sources.interiorBuildModels,
        interiorBuildAnimList = sources.interiorBuildAnimList,
        exteriorBuildModels = sources.exteriorBuildModels,
        exteriorBuildAnimList = sources.exteriorBuildAnimList,
        buildAnim = sources.buildAnim,
      },
      parameters = { mapRecord = fxMapRecord(mapSymbol), selections = selections },
      outputs = { geometryBanks = fxGeometryBank, textureBanks = fxTextureBank },
      size = "heavy",
    })
  end
  for _, prop in ipairs(FieldEffects.mechanismPropModels) do
    fxBuildingLeaf("field-effects.prop." .. prop.key, prop.mapSymbol, {
      {
        modelMemberId = prop.modelMemberId,
        placed = false,
        descriptorKey = "field-effect:" .. prop.key,
      },
    })
  end
  do
    local heal = FieldEffects.effects.pokemon_center_heal
    fxBuildingLeaf("field-effects.center-heal", heal.mapSymbol, {
      { modelMemberId = heal.anchorModelMemberId, placed = true },
      { modelMemberId = heal.machineModelMemberId, placed = true },
      { modelMemberId = heal.ballModelMemberId, placed = false },
    })
  end
  -- Celebi, Lugia, Ho-Oh models and cinematic variants.
  do
    local celebi = FieldEffects.legendEffects.celebi
    fxLegendModelLeaf(
      "field-effects.model.celebi",
      celebi.archive,
      celebi.modelMemberId,
      "field-effect:celebi-time-travel",
      celebi.animations
    )
  end
  for index, model in ipairs(FieldEffects.legendEffects.lugia.models) do
    local archiveAlias = model.cinematic and fxLugiaCinematicAlias or FieldEffects.legendEffects.lugia.archive
    fxLegendModelLeaf(
      "field-effects.lugia." .. (index - 1),
      archiveAlias,
      model.memberId,
      "field-effect:lugia-appearance:" .. model.id,
      model.animations,
      model.cinematic == true
    )
  end
  for _, model in ipairs(FieldEffects.legendEffects.hoOh.models) do
    fxLegendModelLeaf(
      "field-effects.hooh." .. model.id,
      fxDemoAlias,
      model.memberId,
      "field-effect:ho-oh-appearance:" .. model.id,
      model.animations
    )
  end
  for _, scene in ipairs(FieldEffects.legendEffects.hoOh.cinematicScenes) do
    for variant, memberId in ipairs(scene.modelMembers) do
      local animations = {}
      for animationIndex, format in ipairs(scene.animationFormats) do
        local _, kind = fxAnimationKind(format)
        animations[#animations + 1] = {
          memberId = memberId + animationIndex,
          format = format,
          id = string.format("cinematic.%s.%d.%s", scene.scene, variant - 1, kind),
        }
      end
      fxLegendModelLeaf(
        string.format("field-effects.hooh-cinematic.%s.%d", scene.scene, variant - 1),
        fxHoOhCinematicAlias,
        memberId,
        string.format("field-effect:ho-oh-appearance:cinematic.%s.%d", scene.scene, variant - 1),
        animations,
        true
      )
    end
  end
  -- Ho-Oh leaf screens (heartgold only, as the oracle selects them).
  if version.id == "heartgold" then
    local leaf = FieldEffects.legendEffects.hoOh.leaf
    for _, layer in ipairs(leaf.layers) do
      for frameIndex, memberId in ipairs(layer.members) do
        addFieldEffects({
          name = string.format("field-effects.hooh-leaf.%s.%d", layer.name, frameIndex - 1),
          operation = "nitro.g2d.screen",
          sources = {
            character = fxMember(fxDemoAlias, leaf.charMemberId),
            palette = fxMember(fxDemoAlias, leaf.paletteMemberId),
            screen = fxMember(fxDemoAlias, memberId),
          },
          parameters = { transparentZero = true, backdrop = false, forcePaletteZero = true },
          outputs = { image = fxSha1Image() },
          size = "normal",
        })
      end
    end
  end
  -- Hideout traps and the alarm overlay.
  for _, trap in ipairs(FieldEffects.hideoutTrapModels) do
    fxLegendModelLeaf(
      "field-effects.trap." .. trap.key,
      FieldEffects.hideoutEffectArchive,
      trap.memberId,
      "field-effect:" .. trap.key,
      trap.animations
    )
  end
  do
    local overlay = FieldEffects.hideoutAlarmOverlay
    addFieldEffects({
      name = "field-effects.alarm-overlay",
      operation = "nitro.g2d.screen",
      sources = {
        character = fxMember(FieldEffects.hideoutEffectArchive, overlay.charMemberId),
        palette = fxMember(FieldEffects.hideoutEffectArchive, overlay.paletteMemberId),
        screen = fxMember(FieldEffects.hideoutEffectArchive, overlay.screenMemberId),
      },
      parameters = { transparentZero = true, backdrop = true },
      outputs = { image = fxSha1Image() },
      size = "normal",
    })
  end
  -- Legendary scene parts (wing/stage/unown/egg/lighthouse/walls/arrows).
  local fxLegendLeafArchives = {
    fuchsiaWallParts = "NARC_a_2_4_6",
    viridianArrowParts = "NARC_a_2_5_5",
  }
  for _, partKind in ipairs({
    "wingParts",
    "stageParts",
    "unownParts",
    "eggParts",
    "lighthouseParts",
    "fuchsiaWallParts",
    "viridianArrowParts",
  }) do
    local partArchive = fxLegendLeafArchives[partKind] or fxDemoAlias
    for _, part in ipairs(FieldEffects.legendEffects[partKind]) do
      local clips = {}
      for _, phase in ipairs(part.phases) do
        for _, anim in ipairs(phase.anims) do
          local _, kind = fxAnimationKind(anim.format)
          local clipId = phase.role .. "." .. kind
          clips[#clips + 1] = {
            id = clipId,
            semanticName = clipId,
            source = fxMember(partArchive, anim.memberId),
            nameFromSource = true,
            stripSource = true,
            dropEmpty = true,
          }
        end
      end
      fxModelLeaf(
        "field-effects.legend." .. part.key,
        partArchive,
        part.modelMemberId,
        "field-effect:" .. part.key,
        clips
      )
    end
  end
  -- Lance departure model and sprite renders.
  do
    local lance = FieldEffects.lanceDeparture
    fxLegendModelLeaf(
      "field-effects.lance-model",
      lance.modelArchive,
      lance.model.memberId,
      "field-effect:lance_departure",
      lance.model.animations
    )
    local function fxSpriteAnimationLeaf(name, sprite, sequenceId)
      addFieldEffects({
        name = name,
        operation = "nitro.g2d.animation",
        sources = {
          character = fxMember(fxLanceSpriteAlias, sprite.charMemberId),
          palette = fxMember(fxLanceSpriteAlias, sprite.paletteMemberId),
          cells = fxMember(fxLanceSpriteAlias, sprite.cellMemberId),
          animation = fxMember(fxLanceSpriteAlias, sprite.animationMemberId),
        },
        parameters = { sequenceId = sequenceId },
        outputs = { frames = fxSha1Image() },
        size = "normal",
      })
    end
    local function fxSpriteCellLeaf(name, sprite)
      addFieldEffects({
        name = name,
        operation = "nitro.g2d.cell",
        sources = {
          character = fxMember(fxLanceSpriteAlias, sprite.charMemberId),
          palette = fxMember(fxLanceSpriteAlias, sprite.paletteMemberId),
          cells = fxMember(fxLanceSpriteAlias, sprite.cellMemberId),
        },
        parameters = { cellId = 0 },
        outputs = { image = fxSha1Image() },
        size = "normal",
      })
    end
    for _, sequenceId in ipairs(lance.trainerSequences) do
      fxSpriteAnimationLeaf("field-effects.lance-trainer." .. sequenceId, lance.trainer, sequenceId)
    end
    fxSpriteCellLeaf("field-effects.lance-flyer", lance.flyer)
    local flyGenders = {}
    for gender in pairs(lance.flyCutIn.trainers) do
      flyGenders[#flyGenders + 1] = gender
    end
    table.sort(flyGenders)
    for _, gender in ipairs(flyGenders) do
      local trainer = lance.flyCutIn.trainers[gender]
      for _, sequenceId in ipairs(lance.flyCutIn.trainerSequences) do
        fxSpriteAnimationLeaf("field-effects.flycutin." .. gender .. "." .. sequenceId, trainer, sequenceId)
      end
    end
    fxSpriteCellLeaf("field-effects.flycutin-flyer", lance.flyCutIn.flyer)
  end
  -- Arceus montage layers and sprite.
  local fxMontageFileIds = {}
  do
    local seen = {}
    for _, command in ipairs(FieldEffects.legendEffects.arceusTimeline) do
      if command[1] == 6 and not seen[command[3]] then
        seen[command[3]] = true
        fxMontageFileIds[#fxMontageFileIds + 1] = command[3]
      end
    end
    table.sort(fxMontageFileIds)
  end
  do
    local montage = FieldEffects.legendEffects.montage
    for _, fileId in ipairs(fxMontageFileIds) do
      addFieldEffects({
        name = "field-effects.montage-layer." .. fileId,
        operation = "nitro.g2d.screen",
        sources = {
          character = fxMember(fxMontageAlias, fileId + montage.charOffset),
          palette = fxMember(fxMontageAlias, fileId + montage.paletteOffset),
          screen = fxMember(fxMontageAlias, fileId),
        },
        parameters = { transparentZero = true, backdrop = false },
        outputs = { image = fxSha1Image() },
        size = "normal",
      })
    end
    addFieldEffects({
      name = "field-effects.montage-sprite",
      operation = "nitro.g2d.animation",
      sources = {
        character = fxMember(fxMontageAlias, montage.spriteCharMemberId),
        palette = fxMember(fxMontageAlias, montage.spritePaletteMemberId),
        cells = fxMember(fxMontageAlias, montage.spriteCellMemberId),
        animation = fxMember(fxMontageAlias, montage.spriteAnimationMemberId),
      },
      parameters = { sequenceId = 0, frameIds = { 0 } },
      outputs = { frames = fxSha1Image() },
      size = "normal",
    })
  end
  local fieldEffectsRootOutputs = {
    index = { kind = "file", path = FieldEffectAssetCache.indexPath() },
  }
  for kind in pairs(FieldEffectAssetCache.newIndex().effects) do
    fieldEffectsRootOutputs[kind] = { kind = "file", path = FieldEffectAssetCache.definitionPath(kind) }
  end
  for _, prop in ipairs(FieldEffects.mechanismPropModels) do
    fieldEffectsRootOutputs[prop.key] = {
      kind = "file",
      path = FieldEffectAssetCache.definitionPath(prop.key),
    }
  end
  addFieldEffects({
    name = "field-effects",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = fieldEffectsRootOutputs,
    size = "jumbo",
  })
  return fieldEffectsRecipe
end
return {
  buildFieldEffectsFinalize = buildFieldEffectsFinalize,
  families = families,
  fieldEffectsLeafNames = fieldEffectsLeafNames,
}
