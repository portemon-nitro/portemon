-- Battle input-family source bindings for the production plan.
--
-- The families below are catalog-only in this slice: move battle
-- facts, trainer records, and encounter tables normalized from NARC
-- members, message banks, and Lua-owned config tables. They carry no
-- selectors (each family stages its whole semantic payload plus a
-- completion marker). Presentation leaves (trainer pictures, balls,
-- scenes, effects) reuse distinct native pipelines and land as
-- follow-up slices with their own oracle parity; the evolution leaf
-- below is the first such slice.

local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local BattleGlobal = require("romdump.src.build.recipes.BattleGlobal")
local BattleSources = require("romdump.src.config.BattleSources")
local FieldMessages = require("romdump.src.config.FieldMessages")
local HgssArchives = require("romdump.src.config.HgssArchives")
local MapSources = require("romdump.src.config.MapSources")
local ItemSources = require("romdump.src.config.ItemSources")
local MonSources = require("romdump.src.config.MonSources")
local charmap = require("romdump.src.catalog.hgss.charmap")

local Battle = {}

local function keyRows(source)
  local ids = {}
  for nativeId in pairs(source) do
    if type(nativeId) == "number" then
      ids[#ids + 1] = nativeId
    end
  end
  table.sort(ids)
  local rows = {}
  for _, nativeId in ipairs(ids) do
    rows[#rows + 1] = { nativeId = nativeId, key = source[nativeId] }
  end
  return rows
end

local function charmapRecords()
  local glyphs = {}
  for code, text in pairs(charmap.glyphs) do
    glyphs[#glyphs + 1] = { code = code, text = text }
  end
  table.sort(glyphs, function(left, right)
    return left.code < right.code
  end)
  local controls = {}
  for code, name in pairs(charmap.controlNames) do
    controls[#controls + 1] = { code = code, name = name }
  end
  table.sort(controls, function(left, right)
    return left.code < right.code
  end)
  return glyphs, controls
end

local function moveBindings()
  local rows = {}
  for nativeId = 1, MonSources.NUM_MOVES do
    local key = assert(MonSources.moveKeys[nativeId], "move identity has no key: " .. nativeId)
    local binding = assert(BattleSources.moveBindings[key], "move has no behavior binding: " .. key)
    rows[#rows + 1] = {
      nativeId = nativeId,
      key = key,
      behavior = assert(binding.key, "move binding carries no behavior key: " .. key),
      paramsNativeId = assert(binding.params.nativeId, "move binding carries no native id: " .. key),
    }
  end
  return rows
end

local function prizeMoneyRates()
  local rows = {}
  for class = 0, 128 do
    local rate = BattleSources.prizeMoneyRates[class]
    assert(type(rate) == "number", "trainer class has no prize rate: " .. class)
    rows[#rows + 1] = { class = class, rate = rate }
  end
  return rows
end

local function encounterMusic()
  local music = BattleSources.trainerEncounterMusic
  local entries = {}
  for class, record in pairs(music) do
    if type(class) == "number" then
      entries[#entries + 1] = { class = class, johto = record.johto, kanto = record.kanto }
    end
  end
  table.sort(entries, function(left, right)
    return left.class < right.class
  end)
  return {
    default = { johto = music.default.johto, kanto = music.default.kanto },
    entries = entries,
  }
end

local function movementTypes()
  local names = {}
  for _, row in ipairs(MapSources.objectMovementTypes) do
    names[row.id + 1] = row.value
  end
  return names
end

local function encountersParameters()
  local source = BattleSources.encounterSources
  local roamerRoutes = {}
  for _, symbol in ipairs(BattleSources.roamerSources.routes) do
    roamerRoutes[#roamerRoutes + 1] = symbol
  end
  local roamerAdjacency = {}
  for _, neighbours in ipairs(BattleSources.roamerSources.adjacency) do
    local copy = {}
    for _, neighbour in ipairs(neighbours) do
      copy[#copy + 1] = neighbour
    end
    roamerAdjacency[#roamerAdjacency + 1] = copy
  end
  local roamerSlots = {}
  for _, slot in ipairs(BattleSources.roamerSources.slots) do
    roamerSlots[#roamerSlots + 1] = {
      slot = slot.slot,
      key = slot.key,
      species = slot.species,
      level = slot.level,
      regionMin = slot.regionMin,
      regionCount = slot.regionCount,
    }
  end
  return {
    versionId = nil, -- filled per version below
    encounterLayout = {
      memberSize = source.memberSize,
      landSlots = source.landSlots,
      surfSlots = source.surfSlots,
      rockSlots = source.rockSlots,
      rodSlots = source.rodSlots,
      radioSlots = source.radioSlots,
      offsets = {
        walkRate = source.offsets.walkRate,
        surfRate = source.offsets.surfRate,
        rockRate = source.offsets.rockRate,
        oldRate = source.offsets.oldRate,
        goodRate = source.offsets.goodRate,
        superRate = source.offsets.superRate,
        landLevels = source.offsets.landLevels,
        morning = source.offsets.morning,
        day = source.offsets.day,
        night = source.offsets.night,
        radioHoenn = source.offsets.radioHoenn,
        radioSinnoh = source.offsets.radioSinnoh,
        surf = source.offsets.surf,
        rock = source.offsets.rock,
        oldRod = source.offsets.oldRod,
        goodRod = source.offsets.goodRod,
        superRod = source.offsets.superRod,
        landSwarm = source.offsets.landSwarm,
        surfSwarm = source.offsets.surfSwarm,
        nightFish = source.offsets.nightFish,
        fishSwarm = source.offsets.fishSwarm,
      },
    },
    slotWeights = {
      land = BattleSources.slotWeights.land,
      surf = BattleSources.slotWeights.surf,
      rod = BattleSources.slotWeights.rod,
      rock = BattleSources.slotWeights.rock,
    },
    replacementSlots = {
      radioFirst = BattleSources.replacementSlots.radioFirst,
      radioSecond = BattleSources.replacementSlots.radioSecond,
      landSwarm = BattleSources.replacementSlots.landSwarm,
      surfSwarm = BattleSources.replacementSlots.surfSwarm,
      nightFishRods = BattleSources.replacementSlots.nightFishRods,
      fishSwarmRods = BattleSources.replacementSlots.fishSwarmRods,
    },
    speciesKeys = keyRows(MonSources.speciesKeys),
    roamerSources = {
      routes = roamerRoutes,
      adjacency = roamerAdjacency,
      slots = roamerSlots,
    },
    safariObjects = (function()
      local rows = {}
      for _, object in ipairs(BattleSources.safariObjects) do
        local row = {
          width = object.width,
          height = object.height,
          objectType = object.objectType,
          placementRequiresSurf = object.placementRequiresSurf,
          modelKey = object.modelKey,
        }
        if object.femaleModelKey ~= nil then
          row.femaleModelKey = object.femaleModelKey
        end
        rows[#rows + 1] = row
      end
      return rows
    end)(),
  }
end

local function battleDataParameters(version)
  local glyphs, controls = charmapRecords()
  return {
    versionId = version.id,
    language = assert(MonSources.versionLanguages[version.id]),
    moveKeys = (function()
      local rows = {}
      for nativeId = 1, MonSources.NUM_MOVES do
        rows[#rows + 1] = { nativeId = nativeId, key = assert(MonSources.moveKeys[nativeId]) }
      end
      return rows
    end)(),
    moveBindings = moveBindings(),
    damageCategories = keyRows(MonSources.damageCategories),
    typeKeys = keyRows(MonSources.typeKeys),
    messageBanks = {
      moveName = MonSources.messageBanks.moveName,
      moveDescription = MonSources.messageBanks.moveDescription,
    },
    messageCounts = {
      moves = MonSources.messageCounts.moves,
    },
    charmap = {
      version = FieldMessages.charmapVersion,
      glyphs = glyphs,
      controlNames = controls,
    },
  }
end

local function trainersParameters(version)
  local glyphs, controls = charmapRecords()
  local layout = BattleSources.trainerSources
  return {
    versionId = version.id,
    trainerLayout = {
      recordSize = layout.recordSize,
      memberSizes = {
        layout.memberSizes[0],
        layout.memberSizes[1],
        layout.memberSizes[2],
        layout.memberSizes[3],
      },
      speciesMask = layout.speciesMask,
      formShift = layout.formShift,
      rivalClass = layout.rivalClass,
      aiDoublesBit = layout.aiDoublesBit,
      memberAlignment = layout.memberAlignment,
    },
    prizeMoneyRates = prizeMoneyRates(),
    encounterMusic = encounterMusic(),
    movementTypes = movementTypes(),
    messageBanks = {
      trainerNames = BattleSources.trainerNames.messageBank,
    },
    fieldMessages = {
      memberId = BattleSources.trainerFieldMessages.memberId,
      offsetSize = BattleSources.trainerFieldMessages.offsetSize,
      pairSize = BattleSources.trainerFieldMessages.pairSize,
      messageBank = BattleSources.trainerFieldMessages.messageBank,
    },
    itemKeys = keyRows(ItemSources.itemKeys),
    speciesKeys = keyRows(MonSources.speciesKeys),
    moveKeys = keyRows(MonSources.moveKeys),
    charmap = {
      version = FieldMessages.charmapVersion,
      glyphs = glyphs,
      controlNames = controls,
    },
  }
end

-- Trainer pictures are demand-scoped singleton recipes: one frames leaf
-- and one palette leaf per selected (side, classKey), declared from the
-- frozen TRAINER_PICTURES tables, plus the selector-scoped emit.bundle
-- root declared in families() below. Frame counts stay inside the
-- selected all-sequences frames job; no per-frame jobs are allocated.
local TRAINER_PICTURE_FRONT_SLOTS = { 80, 96, 112, 128, 144, 160, 176 }
local TRAINER_PICTURE_BACK_SLOTS = { 48, 64, 80, 96, 112 }

---@return table[]
local function trainerPictureClassRows()
  local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
  local pictures = BattlePresentationSources.TRAINER_PICTURES
  local rows = {}
  local frontIds = {}
  for id in pairs(pictures.frontClasses) do
    frontIds[#frontIds + 1] = id
  end
  table.sort(frontIds)
  for _, id in ipairs(frontIds) do
    local classKey = pictures.frontClasses[id]
    rows[#rows + 1] = {
      side = "front",
      classKey = classKey,
      classId = id,
      paletteBanks = pictures.frontPaletteBanks[classKey] or 1,
      framesFamily = "battle-trainer-picture.front-" .. classKey .. ".frames",
      paletteFamily = "battle-trainer-picture.front-" .. classKey .. ".palette",
    }
  end
  local backKeys = {}
  for classKey in pairs(pictures.backClasses) do
    backKeys[#backKeys + 1] = classKey
  end
  table.sort(backKeys)
  for _, classKey in ipairs(backKeys) do
    rows[#rows + 1] = {
      side = "back",
      classKey = classKey,
      classId = pictures.backClasses[classKey],
      paletteBanks = 1,
      framesFamily = "battle-trainer-picture.back-" .. classKey .. ".frames",
      paletteFamily = "battle-trainer-picture.back-" .. classKey .. ".palette",
    }
  end
  return rows
end

Battle.trainerPictureClassRows = trainerPictureClassRows

-- Builds the battle-trainer-picture emit.bundle finalize payload from the
-- adopted frames/palette leaf projections. The record and marker mirror
-- the oracle leaf exactly: published sequences/frames with source-index
-- slot variants, palette words, backpic throw offsets, and the marker
-- hash over the entry plus per-file pixel/sidecar hashes the leaves
-- project. `selector` is {side, classKey}; romSha1/versionId are the
-- frozen profile identities.
function Battle.buildBattleTrainerPictureFinalize(selector, framesResult, paletteResult, romSha1, versionId)
  local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
  local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
  local Hashing = require("romdump.src.build.Hashing")
  local row
  for _, candidate in ipairs(trainerPictureClassRows()) do
    if candidate.side == selector.side and candidate.classKey == selector.classKey then
      row = candidate
      break
    end
  end
  assert(row ~= nil, "unknown battle-trainer-picture class")
  local selectorText = selector.side .. ":" .. selector.classKey
  local drawablePrefix = "trainer:" .. selectorText
  local sequences = assert(framesResult.sequences, "trainer picture frames result carries no sequences")
  assert(#sequences > 0, "trainer picture frames result carries no sequences")
  local imageHashes, sidecarHashes, references = {}, {}, {}
  local referenceSeen = {}
  local function addReference(path)
    if not referenceSeen[path] then
      referenceSeen[path] = true
      references[#references + 1] = path
    end
  end
  local publishedSequences = {}
  local firstFrameResult
  for _, sequence in ipairs(sequences) do
    local publishedFrames = {}
    for _, frame in ipairs(sequence.frames) do
      assert(
        frame.pixelsSha1 ~= nil and frame.sourceIndices ~= nil,
        "trainer picture frame result lacks its source-index projection"
      )
      if imageHashes[frame.path] == nil then
        imageHashes[frame.path] = frame.pixelsSha1
      end
      assert(imageHashes[frame.path] == frame.pixelsSha1, "trainer picture frame hash disagrees for " .. frame.path)
      addReference(frame.path)
      local variants = {}
      for _, variant in ipairs(frame.sourceIndices) do
        variants["slot:" .. variant.firstSlot] = { path = variant.path, firstSlot = variant.firstSlot }
        sidecarHashes[variant.path] = variant.sha1
        addReference(variant.path)
      end
      local drawableKey
      if sequence.sequenceId == 0 then
        drawableKey = frame.frameId == 0 and drawablePrefix or drawablePrefix .. ":frame:" .. frame.frameId
      else
        drawableKey = drawablePrefix .. ":sequence:" .. sequence.sequenceId .. ":frame:" .. frame.frameId
      end
      if sequence.sequenceId == 0 and frame.frameId == 0 then
        firstFrameResult = frame
      end
      publishedFrames[#publishedFrames + 1] = {
        drawableKey = drawableKey,
        image = frame.path,
        rasterOffset = frame.emptyCell and { x = 0, y = 0 } or { x = frame.originX, y = frame.originY },
        durationTicks = frame.duration,
        sourceFrame = frame.frameId,
        userAttr = frame.userAttr or 0,
        sourceIndices = {
          format = "source-index-rgba8",
          plane = "mainObj",
          width = frame.width,
          height = frame.height,
          variants = variants,
        },
      }
    end
    assert(#publishedFrames > 0, "trainer picture sequence carries no frames")
    publishedSequences[#publishedSequences + 1] = {
      sourceSequence = sequence.sequenceId,
      playMode = sequence.playMode,
      loopStartFrameIdx = sequence.loopStartFrameIdx,
      frames = publishedFrames,
    }
  end
  assert(firstFrameResult ~= nil, "trainer picture frames result lacks sequence zero frame zero")
  local words = {}
  local expectedColors = row.paletteBanks * 16
  assert(
    type(paletteResult.entries) == "table" and #paletteResult.entries == expectedColors,
    "trainer picture palette result does not cover the loaded banks"
  )
  for position, entry in ipairs(paletteResult.entries) do
    assert(
      entry.bank == math.floor((position - 1) / 16) and entry.index == (position - 1) % 16,
      "trainer picture palette entries are out of order at " .. position
    )
    local function channel(value)
      return math.floor((value * 31 + 127) / 255)
    end
    words[position] = channel(entry.r) + channel(entry.g) * 32 + channel(entry.b) * 1024
  end
  local entry = {
    drawableKey = drawablePrefix,
    image = publishedSequences[1].frames[1].image,
    width = firstFrameResult.width,
    height = firstFrameResult.height,
    rasterOffset = firstFrameResult.emptyCell and { x = 0, y = 0 }
      or { x = firstFrameResult.originX, y = firstFrameResult.originY },
    animation = {
      sourceSequence = 0,
      playMode = publishedSequences[1].playMode,
      loopStartFrameIdx = publishedSequences[1].loopStartFrameIdx,
      frames = publishedSequences[1].frames,
      sequences = publishedSequences,
    },
    paletteSource = { words = words },
  }
  if selector.side == "back" then
    local offsets = assert(
      BattlePresentationSources.TRAINER_PICTURES.throwOffsets[row.classId],
      "trainer backpic has source throw offsets"
    )
    local throwOffsets = {}
    for _, offset in ipairs(offsets) do
      throwOffsets[#throwOffsets + 1] = { x = offset.x, y = offset.y }
    end
    entry.throwOffsets = throwOffsets
  end
  local record = {
    schema = BattlePresentationSchema.TRAINER_PICTURE_SCHEMA,
    selector = selectorText,
    catalogIdentity = versionId .. ":" .. romSha1,
    entry = entry,
  }
  local valid, schemaErr = pcall(BattlePresentationSchema.assertTrainerPicture, record)
  assert(valid, "trainer picture record violates its generated contract: " .. tostring(schemaErr))
  table.sort(references)
  local marker = BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      selector = selectorText,
      entry = entry,
      images = imageHashes,
      sourceIndices = sidecarHashes,
    })
  )
  return {
    records = {
      { role = "record", kind = "lua", value = record },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

-- Battle balls are demand-scoped singleton recipes like trainer
-- pictures: per selected itemKey, throw/opening animation leaves (each
-- single-sequence with source-index planes off palette base 48), one
-- palette leaf, and — for represented balls — seal/burst/genericBurst
-- SPL leaves, plus one shared overlay fade-color leaf. The
-- selector-scoped emit.bundle root `battle-ball` is declared in
-- families() below.
local BALL_SOURCE_SLOTS = { 48, 64, 80, 96 }

---@return table[]
local function ballRows()
  local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
  local pictures = BattlePresentationSources.BALL_PICTURES
  local particles = BattlePresentationSources.BALL_PARTICLES
  local rows = {}
  for itemKey, entry in pairs(pictures.entries) do
    local particleEntry = particles.entries[itemKey]
    local represented = particles.unrepresented[itemKey] == nil
    assert(particleEntry ~= nil or not represented, "ball sprite has particle sources: " .. itemKey)
    local prefix = "battle-ball." .. itemKey
    rows[#rows + 1] = {
      itemKey = itemKey,
      ballId = entry.ballId,
      animationMember = entry.animationMember,
      cellMember = entry.cellMember,
      characterMember = entry.characterMember,
      paletteMember = entry.paletteMember,
      represented = represented,
      sealMember = particleEntry and particleEntry.sealMember,
      sealEmitterCount = particleEntry and particleEntry.sealEmitterCount,
      burstMember = particleEntry and particleEntry.burstMember,
      burstEmitterCount = particleEntry and particleEntry.burstEmitterCount,
      burstClickEmitter = particleEntry and particleEntry.burstClickEmitter,
      throwFamily = prefix .. ".throw",
      openingFamily = prefix .. ".opening",
      paletteFamily = prefix .. ".palette",
      sealFamily = prefix .. ".seal",
      burstFamily = prefix .. ".burst",
      genericFamily = prefix .. ".generic-burst",
    }
  end
  table.sort(rows, function(left, right)
    return left.ballId < right.ballId
  end)
  return rows
end

Battle.ballRows = ballRows

Battle.BALL_FADE_FAMILY = "battle-ball.fade-colors"

-- Builds the battle-ball emit.bundle finalize payload from the adopted
-- throw/opening/palette/fade/particle leaf projections. The record and
-- marker mirror the oracle leaf exactly: throw and opening frames with
-- source-index slot variants, the overlay fade word, palette words,
-- optional particle sets, and the marker hash over the entry plus the
-- projected per-file pixel/sidecar/texture hashes. `selector` is
-- {itemKey}; romSha1/versionId are the frozen profile identities.
function Battle.buildBattleBallFinalize(
  selector,
  throwResult,
  openingResult,
  paletteResult,
  fadeResult,
  sealResult,
  burstResult,
  genericResult,
  romSha1,
  versionId
)
  local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
  local Hashing = require("romdump.src.build.Hashing")
  local row
  for _, candidate in ipairs(ballRows()) do
    if candidate.itemKey == selector.itemKey then
      row = candidate
      break
    end
  end
  assert(row ~= nil, "unknown battle-ball item")
  local itemKey = row.itemKey
  local selectorText = "ball:" .. itemKey
  local imageHashes, sidecarHashes, rasterHashes, references = {}, {}, {}, {}
  local referenceSeen = {}
  local function addReference(path)
    if not referenceSeen[path] then
      referenceSeen[path] = true
      references[#references + 1] = path
    end
  end
  local function publishedFrames(result, drawablePrefix, label)
    local frames = assert(result.frames, label .. " result carries no frames")
    assert(#frames > 0, label .. " result carries no frames")
    local published = {}
    for index, frame in ipairs(frames) do
      assert(frame.frameId == index - 1, label .. " frames are out of order at " .. index)
      assert(
        frame.pixelsSha1 ~= nil and frame.sourceIndices ~= nil,
        label .. " frame result lacks its source-index projection"
      )
      if imageHashes[frame.path] == nil then
        imageHashes[frame.path] = frame.pixelsSha1
      end
      assert(imageHashes[frame.path] == frame.pixelsSha1, label .. " frame hash disagrees for " .. frame.path)
      addReference(frame.path)
      local variants = {}
      for _, variant in ipairs(frame.sourceIndices) do
        variants["slot:" .. variant.firstSlot] = { path = variant.path, firstSlot = variant.firstSlot }
        sidecarHashes[variant.path] = variant.sha1
        addReference(variant.path)
      end
      published[#published + 1] = {
        drawableKey = drawablePrefix .. ":" .. itemKey .. ":" .. (index - 1),
        image = frame.path,
        width = frame.width,
        height = frame.height,
        durationTicks = frame.duration,
        sourceIndices = {
          format = "source-index-rgba8",
          plane = "mainObj",
          width = frame.width,
          height = frame.height,
          variants = variants,
        },
      }
    end
    return published
  end
  local frames = publishedFrames(throwResult, "battle-ball", "battle-ball throw")
  local openingFrames = publishedFrames(openingResult, "battle-ball-open", "battle-ball opening")
  local fadeWords = assert(fadeResult.words, "battle-ball fade result carries no words")
  local fadeColor = fadeWords[row.ballId + 1]
  assert(type(fadeColor) == "number" and fadeColor < 0x8000, "battle-ball fade color is not BGR555")
  assert(
    type(paletteResult.entries) == "table" and #paletteResult.entries == 16,
    "battle-ball palette result does not cover bank zero"
  )
  local words = {}
  for position, entry in ipairs(paletteResult.entries) do
    assert(
      entry.bank == 0 and entry.index == position - 1,
      "battle-ball palette entries are out of order at " .. position
    )
    local function channel(value)
      return math.floor((value * 31 + 127) / 255)
    end
    words[position] = channel(entry.r) + channel(entry.g) * 32 + channel(entry.b) * 1024
  end
  local entry = {
    frames = frames,
    opening = {
      playMode = openingResult.playMode,
      loopStartFrameIdx = openingResult.loopStartFrameIdx,
      frames = openingFrames,
    },
    fadeColor = fadeColor,
    paletteSource = { words = words },
  }
  if row.represented then
    assert(#openingFrames >= 3, "battle-ball opening animation reaches its third frame")
    local function particleSet(result, label)
      assert(result ~= nil, label .. " result is not adopted")
      assert(
        type(result.texturePaths) == "table" and type(result.textureSha1s) == "table",
        label .. " result lacks its texture projection"
      )
      assert(#result.texturePaths == #result.textureSha1s, label .. " texture hashes disagree with its paths")
      for index, path in ipairs(result.texturePaths) do
        rasterHashes[path] = result.textureSha1s[index]
        addReference(path)
      end
      return { emitters = result.emitters, textures = result.textures }
    end
    local burst = particleSet(burstResult, "battle-ball burst")
    assert(
      type(burst.emitters) == "table" and row.burstClickEmitter < #burst.emitters,
      "battle-ball click emitter is outside its burst set"
    )
    entry.particles = {
      seal = particleSet(sealResult, "battle-ball seal"),
      burst = burst,
      genericBurst = particleSet(genericResult, "battle-ball generic burst"),
      clickEmitter = row.burstClickEmitter,
      burstStartTick = openingFrames[1].durationTicks + openingFrames[2].durationTicks + 1,
    }
  end
  local record = {
    schema = BattlePresentationSchema.BALL_SCHEMA,
    selector = selectorText,
    catalogIdentity = versionId .. ":" .. romSha1,
    entry = entry,
  }
  local valid, schemaErr = pcall(BattlePresentationSchema.assertBall, record)
  assert(valid, "battle-ball record violates its generated contract: " .. tostring(schemaErr))
  table.sort(references)
  local marker = BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      selector = selectorText,
      entry = entry,
      images = imageHashes,
      rasterImages = rasterHashes,
      sourceIndices = sidecarHashes,
    })
  )
  return {
    records = {
      { role = "record", kind = "lua", value = record },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

-- Evolution is a demand-scoped singleton recipe like trainer pictures
-- and balls: generic leaves (SPL particles, three BG screen bakes, two
-- cursor sequences, the menu text palette) plus the singleton
-- emit.bundle root `battle-evolution` declared in families() below. The
-- evolution message entries stay in the global battle-presentation
-- pipeline; this recipe stages no message records.
Battle.EVOLUTION_LEAF_NAMES = {
  "battle-evolution.particles",
  "battle-evolution.main",
  "battle-evolution.sub",
  "battle-evolution.menu",
  "battle-evolution.cursor-idle",
  "battle-evolution.cursor-select",
  "battle-evolution.text-palette",
}

-- Builds the battle-evolution emit.bundle finalize payload from the
-- adopted leaf projections. The record and marker mirror the oracle
-- leaf exactly: the plain SPL particle set, the three 256x192 BG bakes,
-- the cursor idle/select animations (empty cells stage the pinned 1x1
-- transparent drawable at offset {0,0}), the sixteen menu text colors,
-- and the marker hash over the bundle plus the projected per-file
-- pixel/texture hashes.
function Battle.buildBattleEvolutionFinalize(
  mainResult,
  subResult,
  menuResult,
  cursorIdleResult,
  cursorSelectResult,
  textPaletteResult,
  particlesResult,
  romSha1,
  versionId
)
  local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
  local Hashing = require("romdump.src.build.Hashing")
  local imageHashes, rasterHashes, references = {}, {}, {}
  local referenceSeen = {}
  local function addReference(path)
    if not referenceSeen[path] then
      referenceSeen[path] = true
      references[#references + 1] = path
    end
  end
  local function screenLayer(result, layer)
    assert(result ~= nil, "battle-evolution " .. layer .. " result is not adopted")
    local expectedPath = BattlePresentationCache.evolutionGraphicsPath(layer)
    assert(result.path == expectedPath, "battle-evolution " .. layer .. " result path disagrees")
    assert(
      result.width == 256 and result.height == 192,
      "battle-evolution " .. layer .. " bake is not the visible 256x192 window"
    )
    assert(result.pixelsSha1 ~= nil, "battle-evolution " .. layer .. " result lacks its pixel projection")
    imageHashes[result.path] = result.pixelsSha1
    addReference(result.path)
    return { image = result.path, width = result.width, height = result.height }
  end
  local function cursorAnimation(result, role)
    assert(result ~= nil, "battle-evolution cursor-" .. role .. " result is not adopted")
    local frames = assert(result.frames, "battle-evolution cursor-" .. role .. " result carries no frames")
    assert(#frames > 0, "battle-evolution cursor-" .. role .. " result carries no frames")
    local published = {}
    for index, frame in ipairs(frames) do
      assert(frame.frameId == index - 1, "battle-evolution cursor frames are out of order at " .. index)
      assert(frame.pixelsSha1 ~= nil, "battle-evolution cursor frame result lacks its pixel projection")
      if imageHashes[frame.path] == nil then
        imageHashes[frame.path] = frame.pixelsSha1
      end
      assert(imageHashes[frame.path] == frame.pixelsSha1, "battle-evolution cursor frame hash disagrees")
      addReference(frame.path)
      published[#published + 1] = {
        drawableKey = "battle:evolution-cursor:" .. role .. ":" .. (index - 1),
        image = frame.path,
        width = frame.width,
        height = frame.height,
        rasterOffset = frame.emptyCell and { x = 0, y = 0 } or { x = frame.originX, y = frame.originY },
        durationTicks = frame.duration,
        sourceFrame = index - 1,
        userAttr = frame.userAttr or 0,
      }
    end
    return {
      playMode = result.playMode,
      loopStartFrameIdx = result.loopStartFrameIdx,
      frames = published,
    }
  end
  assert(
    type(textPaletteResult.entries) == "table" and #textPaletteResult.entries == 16,
    "battle-evolution text palette result does not cover its loaded bank"
  )
  local textColors = {}
  for position, entry in ipairs(textPaletteResult.entries) do
    assert(entry.bank == 0 and entry.index == position - 1, "battle-evolution text palette entries are out of order")
    textColors[position] = { r = entry.r, g = entry.g, b = entry.b }
  end
  assert(
    type(particlesResult.texturePaths) == "table" and type(particlesResult.textureSha1s) == "table",
    "battle-evolution particle result lacks its texture projection"
  )
  assert(
    #particlesResult.texturePaths == #particlesResult.textureSha1s,
    "battle-evolution particle texture hashes disagree with its paths"
  )
  for index, path in ipairs(particlesResult.texturePaths) do
    rasterHashes[path] = particlesResult.textureSha1s[index]
    addReference(path)
  end
  local particles = { emitters = particlesResult.emitters, textures = particlesResult.textures }
  local graphics = {
    main = screenLayer(mainResult, "main"),
    sub = screenLayer(subResult, "sub"),
    menu = screenLayer(menuResult, "menu"),
    cursor = {
      animations = {
        idle = cursorAnimation(cursorIdleResult, "idle"),
        select = cursorAnimation(cursorSelectResult, "select"),
      },
    },
    menuTextPalette = { colors = textColors },
  }
  local record = {
    schema = BattlePresentationSchema.EVOLUTION_SCHEMA,
    kind = "evolution",
    catalogIdentity = versionId .. ":" .. romSha1,
    particles = particles,
    graphics = graphics,
  }
  local valid, schemaErr = pcall(BattlePresentationSchema.assertEvolution, record)
  assert(valid, "battle-evolution record violates its generated contract: " .. tostring(schemaErr))
  table.sort(references)
  local marker = BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      kind = "evolution",
      particles = particles,
      graphics = graphics,
      images = imageHashes,
      rasterImages = rasterHashes,
    })
  )
  return {
    records = {
      { role = "record", kind = "lua", value = record },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

-- Battle scenes are demand-scoped selector recipes: one closed native
-- scene leaf per selected {sceneKey} (identity derivable from the key
-- alone, before any source discovery), plus the baseline
-- battle-presentation global prerequisite edge, under the
-- selector-scoped emit.bundle root declared in families() below. All
-- member selection stays frozen Lua policy in the leaf parameters.
---@return table<string, unknown>
local function battleSceneParameters()
  local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
  local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
  local Sources = BattlePresentationSources
  local backgrounds = {}
  for index, key in ipairs(Sources.BACKGROUNDS) do
    local backgroundId = index - 1
    backgrounds[#backgrounds + 1] = {
      key = key,
      id = backgroundId,
      baseCharMember = Sources.baseCharMember(backgroundId),
      basePaletteMembers = {
        Sources.basePaletteMember(backgroundId, 0),
        Sources.basePaletteMember(backgroundId, 1),
        Sources.basePaletteMember(backgroundId, 2),
      },
      lowerBasePaletteMember = Sources.lowerBasePaletteMember(backgroundId),
    }
  end
  local terrainRows = {}
  for key, record in pairs(Sources.TERRAIN) do
    terrainRows[#terrainRows + 1] = { key = key, record = record }
  end
  table.sort(terrainRows, function(left, right)
    return left.record.ordinal < right.record.ordinal
  end)
  local terrains = {}
  local encounterParticles = {}
  for _, row in ipairs(terrainRows) do
    local record = row.record
    terrains[#terrains + 1] = {
      key = row.key,
      type0 = record.type0,
      type1 = record.type1,
      day = record.day,
      evening = record.evening,
      night = record.night,
      playerChar = record.playerChar,
      foeChar = record.foeChar,
    }
    encounterParticles[#encounterParticles + 1] = {
      terrain = row.key,
      sets = Sources.encounterParticleSets(row.key),
    }
  end
  local roles = Sources.ROLES
  return {
    lowerArchive = Sources.LOWER_NARC,
    sceneArchive = Sources.SCENE_NARC,
    particleArchive = Sources.ENCOUNTER_PARTICLES.archiveSymbol,
    sceneSchema = BattlePresentationSchema.SCENE_SCHEMA,
    backgrounds = backgrounds,
    outdoorBackgrounds = Sources.OUTDOOR_BACKGROUNDS,
    times = Sources.TIMES,
    terrains = terrains,
    roles = {
      lowerPalette = roles.lowerPalette,
      lowerObjPalette = roles.lowerObjPalette,
      cursorPalette = roles.cursorPalette,
      hudPalette = roles.hudPalette,
      safariHudPalette = roles.safariHudPalette,
      backdropScreen = roles.backdropScreen,
      terrainCells0 = roles.terrainCells0,
      terrainAnim0 = roles.terrainAnim0,
      terrainCells1 = roles.terrainCells1,
      terrainAnim1 = roles.terrainAnim1,
    },
    terrainPaletteBase = Sources.MAIN_OBJ_PALETTE_BASE.terrain,
    safariHudPaletteBase = Sources.MAIN_OBJ_PALETTE_BASE.safariHud,
    hudPaletteBase = Sources.MAIN_OBJ_PALETTE_BASE.hud,
    hudAuxiliaryPaletteBase = Sources.MAIN_OBJ_PALETTE_BASE.hudAuxiliary,
    encounterParticles = encounterParticles,
    encounterStartTicks = BattlePresentationSchema.ENCOUNTER_START_TICKS,
  }
end

Battle.battleSceneParameters = battleSceneParameters

-- Builds the battle-scene emit.bundle finalize payload from the adopted
-- scene leaf projection. The record is the leaf's staged record; the
-- marker mirrors the oracle sceneMarker exactly over the record plus
-- the leaf-projected payload hashes and tables. `selector` is
-- {sceneKey}; romSha1 is the frozen profile identity.
function Battle.buildBattleSceneFinalize(selector, leafResult, romSha1, _)
  local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
  local Hashing = require("romdump.src.build.Hashing")
  local record = assert(leafResult.record, "battle-scene leaf result carries no record")
  local markerInputs = assert(leafResult.marker, "battle-scene leaf result carries no marker inputs")
  assert(record.key == selector.sceneKey, "battle-scene leaf record names another scene")
  local valid, schemaErr = pcall(BattlePresentationSchema.assertScene, record)
  assert(valid, "battle-scene record violates its generated contract: " .. tostring(schemaErr))
  local marker = BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      key = record.key,
      canvasWidth = record.canvasWidth,
      canvasHeight = record.canvasHeight,
      viewport = record.viewport,
      layers = record.layers,
      introLayer = record.introLayer,
      terrainSprites = record.terrainSprites,
      paletteSource = record.paletteSource,
      encounterParticles = record.encounterParticles,
      encounterParticleImages = markerInputs.particleImageHashes,
      image = markerInputs.imageSha1,
      introImage = markerInputs.introImageSha1,
      terrainSpritePixels = markerInputs.terrainSpritePixels,
      terrainSpriteSourceIndexPixels = markerInputs.terrainSpriteSourceIndexPixels,
      terrainSpriteSourceIndexSafariPixels = markerInputs.terrainSpriteSourceIndexSafariPixels,
      paletteSourcePayload = markerInputs.paletteSourcePayload,
      layerPayloads = {
        {
          characters = markerInputs.charactersSha1,
          baseCharacters = markerInputs.baseCharactersSha1,
          map = markerInputs.map,
          palette = markerInputs.palette,
        },
      },
      buildMetadata = markerInputs.buildMetadata,
    })
  )
  local references = assert(leafResult.paths, "battle-scene leaf result carries no payload paths")
  return {
    records = {
      { role = "record", kind = "lua", value = record },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

-- Battle effects are demand-scoped selector recipes: one closed native
-- lowering leaf per selected {effectKey} (identity derivable from the
-- key alone, before any source discovery), plus the baseline
-- battle-presentation global prerequisite edge, under the
-- selector-scoped emit.bundle root declared in families() below.
---@param version table<string, unknown>
---@return table<string, unknown>
local function battleEffectParameters(version)
  local BattleAnimationSources = require("romdump.src.config.BattleAnimationSources")
  local BattleAnimationSchema = require("libs.assets.src.battle.BattleAnimationSchema")
  local symbols = {}
  local seen = {}
  local function addSymbol(symbol)
    if not seen[symbol] then
      seen[symbol] = true
      symbols[#symbols + 1] = symbol
    end
  end
  local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
  addSymbol(BattleAnimationSources.MOVE_NARC)
  addSymbol("NARC_a_0_6_1")
  addSymbol(BattlePresentationSources.LOWER_NARC)
  addSymbol(BattlePresentationSources.SCENE_NARC)
  for _, symbol in ipairs(BattleAnimationSources.ANIMATION_NARCS) do
    addSymbol(symbol)
  end
  addSymbol(BattlePresentationSources.ENCOUNTER_PARTICLES.archiveSymbol)
  addSymbol("NARC_poketool_waza_waza_tbl")
  table.sort(symbols)
  local archivePaths = {}
  for _, symbol in ipairs(symbols) do
    archivePaths[#archivePaths + 1] = {
      symbol = symbol,
      path = HgssArchives.resolve(symbol, version.id).path,
    }
  end
  -- The native effect operation decodes these tables once from this
  -- parameter; the Lua catalogs below are the only copy.
  local effectSources = {}
  for _, field in ipairs({
    "ANIMATION_NARCS",
    "BACKGROUND_MEMBER_ROWS",
    "BATTLER_PICTURE_TARGETS",
    "CONFIGURED_SPRITE_TASK_COUNT",
    "DISPATCH_ENTRIES",
    "DISPATCH_EXTENT_BYTES",
    "EFFECT_SOUND_BANKS",
    "EMITTER_AXIS_BASE",
    "EMITTER_AXIS_MODE1",
    "EMITTER_AXIS_MODE10",
    "EMITTER_AXIS_MODE12",
    "EMITTER_AXIS_MODE14",
    "EMITTER_AXIS_MODE16",
    "EMITTER_AXIS_MODE18",
    "EMITTER_AXIS_MODE20",
    "EMITTER_AXIS_MODE8",
    "EMITTER_AXIS_POSITIONS",
    "EMITTER_AXIS_ROWS",
    "EMITTER_CAMERA_ANGLES",
    "EMITTER_OFFSET_X",
    "EMITTER_OFFSET_Y",
    "EMITTER_PLACEMENTS",
    "EMITTER_POSITIONS_MODE30",
    "EMITTER_POSITIONS_MODE31",
    "EMITTER_POSITIONS_MODE32",
    "HANDLER_LABELS",
    "LOWER_NARC",
    "MOVE_NARC",
    "OBJECT_WINDOW_BG_ROWS",
    "PARTICLE_RESOURCES",
    "PARTICLE_SOURCE_INPUTS",
    "SCENE_NARC",
    "SIDE_MASK_BRANCHES",
    "SOURCE_INPUTS",
    "SPRITE_EFFECT_MODES",
    "SUPPORTING_OVERLAYS",
    "TRANSITION_NARC",
    "VISUAL_TASK_KINDS",
    "VISUAL_UPDATE_KINDS",
    "provenance",
  }) do
    effectSources["BAS." .. field] = BattleAnimationSources[field]
  end
  for _, field in ipairs({
    "FEEDBACK_DISPLAY_POLICY",
    "MAIN_OBJ_PALETTE_BASE",
    "MANAGED_SPRITE_SLOT_BY_ROLE",
    "MANAGED_SPRITE_TEMPLATE_SLOTS",
  }) do
    effectSources["BPS." .. field] = BattlePresentationSources[field]
  end
  effectSources["MON.moveKeys"] = require("romdump.src.config.MonSources").moveKeys
  effectSources["SNDSEQ.byId"] = require("romdump.src.catalog.hgss.sndseq").byId
  for _, field in ipairs({
    "BATTLER_PARTICLE_CANDIDATES",
    "BATTLER_POSITION_BY_INDEX",
    "BATTLER_POSITION_INDEX",
    "CONFIGURED_SPRITE_PARAMETERS",
    "CONFIGURED_SPRITE_TASKS",
    "NON_MOVE_ANIMATION_ROOTS",
    "PARTICLE_ACTION_PROFILES",
  }) do
    effectSources["UP." .. field] = BattleAnimationSources[field]
  end
  return {
    archivePaths = archivePaths,
    versionId = version.id,
    effectSchema = BattleAnimationSchema.EFFECT_SCHEMA,
    effectSources = effectSources,
  }
end

Battle.battleEffectParameters = battleEffectParameters

-- Builds the battle-effect emit.bundle finalize payload from the
-- adopted effect leaf projection. The record is the leaf's staged
-- record; the marker mirrors the oracle effectMarker exactly over the
-- record fields plus per-payload hashes. `selector` is {effectKey};
-- romSha1 is the frozen profile identity.
function Battle.buildBattleEffectFinalize(selector, leafResult, romSha1, _)
  local BattleAnimationSchema = require("libs.assets.src.battle.BattleAnimationSchema")
  local Hashing = require("romdump.src.build.Hashing")
  local record = assert(leafResult.record, "battle-effect leaf result carries no record")
  local payloads = assert(leafResult.payloads, "battle-effect leaf result carries no payloads")
  assert(record.key == selector.effectKey, "battle-effect leaf record names another effect")
  local valid, schemaErr = pcall(BattleAnimationSchema.assertEffect, record)
  assert(valid, "battle-effect record violates its generated contract: " .. tostring(schemaErr))
  local payloadHashes = {}
  for path, payload in pairs(payloads) do
    payloadHashes[path] = Hashing.hashLua(payload)
  end
  local marker = BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      key = record.key,
      program = record.program,
      dependencies = record.dependencies,
      resources = record.resources,
      requiredContext = record.requiredContext,
      displayPolicy = record.displayPolicy,
      payloads = payloadHashes,
    })
  )
  local references = assert(leafResult.paths, "battle-effect leaf result carries no payload paths")
  return {
    records = {
      { role = "record", kind = "lua", value = record },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

function Battle.families(version)
  local function source(alias)
    return { kind = "rom_file", path = HgssArchives.resolve(alias, version.id).path }
  end
  local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
  local encounters = encountersParameters()
  encounters.versionId = version.id
  local families = {
    {
      name = "battle-data",
      operation = "hgss.battle_data",
      sources = {
        moves = source("moves"),
        messages = source("messages"),
      },
      parameters = battleDataParameters(version),
      outputs = {
        catalog = { kind = "file", path = BattleDataCache.battleDataPath() },
        marker = { kind = "file", path = BattleDataCache.battleDataMarkerPath() },
      },
      size = "normal",
    },
    {
      name = "trainers",
      operation = "hgss.trainers",
      sources = {
        trainerData = source("trainer_data"),
        trainerParties = source("trainer_parties"),
        trainerFieldOffsets = source(BattleSources.trainerFieldMessages.offsetNarc),
        trainerFieldPairs = source(BattleSources.trainerFieldMessages.pairNarc),
        messages = source("messages"),
      },
      parameters = trainersParameters(version),
      outputs = {
        catalog = { kind = "file", path = BattleDataCache.trainersPath() },
        marker = { kind = "file", path = BattleDataCache.trainersMarkerPath() },
      },
      size = "normal",
    },
    {
      name = "battle-trainer-picture",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        record = { kind = "id", directory = "data/generated/battle/trainer-pictures/", suffix = ".lua" },
        marker = { kind = "id", directory = "data/generated/battle/trainer-pictures/", suffix = ".complete" },
      },
      size = "normal",
    },
    {
      name = "battle-ball",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        record = { kind = "id", directory = "data/generated/battle/balls/", suffix = ".lua" },
        marker = { kind = "id", directory = "data/generated/battle/balls/", suffix = ".complete" },
      },
      size = "normal",
    },
    {
      name = "battle-evolution",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        record = { kind = "file", path = BattlePresentationCache.evolutionPath() },
        marker = { kind = "file", path = BattlePresentationCache.evolutionMarkerPath() },
      },
      size = "normal",
    },
    {
      name = "battle-scene",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        record = { kind = "id", directory = "data/generated/battle/scenes/", suffix = ".lua" },
        marker = { kind = "id", directory = "data/generated/battle/scenes/", suffix = ".complete" },
      },
      size = "normal",
    },
    {
      name = "battle-scene.program",
      operation = "hgss.battle_scene",
      sources = {
        lower = source(BattlePresentationSources.LOWER_NARC),
        scene = source(BattlePresentationSources.SCENE_NARC),
        particles = source(BattlePresentationSources.ENCOUNTER_PARTICLES.archiveSymbol),
      },
      parameters = battleSceneParameters(),
      outputs = {
        images = { kind = "key", directory = "assets/generated/battle/scenes/", suffix = ".g4im" },
        sourceIndices = {
          kind = "key",
          directory = "assets/generated/battle/scenes/",
          suffix = "-source-index.rgba8",
        },
        characters = { kind = "key", directory = "data/generated/battle/scenes/", suffix = ".bg3.chars" },
        maps = { kind = "key", directory = "data/generated/battle/scenes/", suffix = ".bg3.map.lua" },
        palettes = {
          kind = "key",
          directory = "data/generated/battle/scenes/",
          suffix = ".bg3.palette.lua",
        },
        nativePalettes = {
          kind = "key",
          directory = "data/generated/battle/scenes/",
          suffix = ".native-palettes.lua",
        },
        provenance = {
          kind = "key",
          directory = "data/generated/battle/provenance/scenes/",
          suffix = ".lua",
        },
      },
      size = "normal",
    },
    {
      name = "battle-effect",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        record = { kind = "id", directory = "data/generated/battle/effects/", suffix = ".lua" },
        marker = { kind = "id", directory = "data/generated/battle/effects/", suffix = ".complete" },
      },
      size = "normal",
    },
    {
      name = "battle-effect.program",
      operation = "hgss.battle_effect",
      sources = {},
      parameters = battleEffectParameters(version),
      outputs = {
        resources = {
          kind = "key",
          directory = "data/generated/battle/resources/",
          suffix = ".lua",
        },
      },
      size = "normal",
    },
    -- The global root is the emit.bundle finalizer over the grouped
    -- leaves declared by BattleGlobal; it emits only the manifest,
    -- provenance, and marker records (leaves publish the images,
    -- source indices, and resources at their final paths).
    {
      name = "battle-presentation",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        manifest = { kind = "file", path = BattlePresentationCache.manifestPath() },
        provenance = { kind = "file", path = BattlePresentationCache.provenancePath() },
        marker = { kind = "file", path = BattlePresentationCache.markerPath() },
      },
      size = "normal",
    },
    {
      name = "encounters",
      operation = "hgss.encounters",
      sources = {
        encounters = source("encounters"),
        bugContestEncounters = { kind = "rom_file", path = "data/mushi/mushi_encount.bin" },
        bugContestTrainers = { kind = "rom_file", path = "data/mushi/mushi_trainer.bin" },
        safari = source("NARC_a_2_3_0"),
        pokeathlon = source("NARC_a_2_5_8"),
      },
      parameters = encounters,
      outputs = {
        catalog = { kind = "file", path = BattleDataCache.encountersPath() },
        marker = { kind = "file", path = BattleDataCache.encountersMarkerPath() },
      },
      size = "normal",
    },
  }
  local pictures = BattlePresentationSources.TRAINER_PICTURES
  local memberOffsets = pictures.memberOffsets
  for _, row in ipairs(trainerPictureClassRows()) do
    local archive =
      HgssArchives.resolve(row.side == "front" and pictures.frontArchive or pictures.backArchive, version.id).path
    local memberBase = row.classId * pictures.membersPerClass
    local function member(offset)
      return { kind = "narc_member", path = archive, memberId = memberBase + offset, lz10 = "auto" }
    end
    local stem = row.side .. "-" .. row.classKey
    families[#families + 1] = {
      name = row.framesFamily,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(memberOffsets.character),
        palette = member(memberOffsets.palette),
        cells = member(memberOffsets.cell),
        animation = member(memberOffsets.animation),
      },
      parameters = {
        allSequences = true,
        emptyCell = "transparent_pixel",
        sourceIndex = {
          paletteBase = BattlePresentationSources.MAIN_OBJ_PALETTE_BASE.trainerSourceIndex,
          firstSlots = row.side == "front" and TRAINER_PICTURE_FRONT_SLOTS or TRAINER_PICTURE_BACK_SLOTS,
        },
      },
      outputs = {
        frames = {
          kind = "stem",
          directory = "assets/generated/battle/trainer-pictures/" .. stem,
          suffix = ".g4im",
        },
        sourceIndices = {
          kind = "id",
          directory = "assets/generated/battle/trainer-" .. stem .. "-source-sequence-",
          suffix = ".source-index.rgba8",
        },
      },
      size = "normal",
    }
    local banks = {}
    for bank = 0, row.paletteBanks - 1 do
      banks[#banks + 1] = bank
    end
    families[#families + 1] = {
      name = row.paletteFamily,
      operation = "nitro.g2d.palette",
      sources = { palette = member(memberOffsets.palette) },
      parameters = { banks = banks },
      outputs = {},
      size = "normal",
    }
  end
  local ballSpritePath = HgssArchives.resolve(BattlePresentationSources.BALL_PICTURES.archive, version.id).path
  local ballParticlePath = HgssArchives.resolve(BattlePresentationSources.BALL_PARTICLES.archive, version.id).path
  local function ballMember(path, memberId)
    return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
  end
  for _, row in ipairs(ballRows()) do
    local function animationLeaf(name, sequenceId, imageDirectory, indexDirectory)
      return {
        name = name,
        operation = "nitro.g2d.animation",
        sources = {
          character = ballMember(ballSpritePath, row.characterMember),
          palette = ballMember(ballSpritePath, row.paletteMember),
          cells = ballMember(ballSpritePath, row.cellMember),
          animation = ballMember(ballSpritePath, row.animationMember),
        },
        parameters = {
          sequenceId = sequenceId,
          emptyCell = "transparent_pixel",
          sourceIndex = {
            paletteBase = BattlePresentationSources.MAIN_OBJ_PALETTE_BASE.contextualBall,
            firstSlots = BALL_SOURCE_SLOTS,
          },
        },
        outputs = {
          frames = { kind = "id", directory = imageDirectory, suffix = ".g4im", minDigits = 0 },
          sourceIndices = { kind = "id", directory = indexDirectory, suffix = ".source-index.rgba8" },
        },
        size = "normal",
      }
    end
    families[#families + 1] = animationLeaf(
      row.throwFamily,
      0,
      "assets/generated/battle/balls/" .. row.itemKey .. "-",
      "assets/generated/battle/battle-ball-" .. row.itemKey .. "-"
    )
    families[#families + 1] = animationLeaf(
      row.openingFamily,
      1,
      "assets/generated/battle/balls/" .. row.itemKey .. "-open-",
      "assets/generated/battle/battle-ball-open-" .. row.itemKey .. "-"
    )
    families[#families + 1] = {
      name = row.paletteFamily,
      operation = "nitro.g2d.palette",
      sources = { palette = ballMember(ballSpritePath, row.paletteMember) },
      parameters = { banks = { 0 } },
      outputs = {},
      size = "normal",
    }
    if row.represented then
      local function particleLeaf(name, kind, memberId, emitterCount)
        return {
          name = name,
          operation = "nitro.spl.particles",
          sources = { source = ballMember(ballParticlePath, memberId) },
          parameters = { emitterCount = emitterCount, shape = "plain" },
          outputs = {
            textures = {
              kind = "id",
              directory = "assets/generated/battle/battle-ball-particles-" .. row.itemKey:lower() .. "-" .. kind .. "-",
              suffix = ".g4im",
              minDigits = 0,
            },
          },
          size = "normal",
        }
      end
      families[#families + 1] = particleLeaf(row.sealFamily, "seal", row.sealMember, row.sealEmitterCount)
      families[#families + 1] = particleLeaf(row.burstFamily, "burst", row.burstMember, row.burstEmitterCount)
      families[#families + 1] = particleLeaf(
        row.genericFamily,
        "genericBurst",
        BattlePresentationSources.BALL_PARTICLES.generic.member,
        BattlePresentationSources.BALL_PARTICLES.generic.emitterCount
      )
    end
  end
  local fadeColors = BattlePresentationSources.BALL_PICTURES.fadeColors
  families[#families + 1] = {
    name = Battle.BALL_FADE_FAMILY,
    operation = "hgss.overlay_words",
    sources = {},
    parameters = {
      cpu = fadeColors.cpu,
      overlayId = fadeColors.overlayId,
      address = fadeColors.address,
      count = fadeColors.count,
    },
    outputs = {},
    size = "normal",
  }
  local evolutionGraphics = BattlePresentationSources.EVOLUTION_GRAPHICS
  local function evolutionMember(archiveSymbol, memberId)
    return {
      kind = "narc_member",
      path = HgssArchives.resolve(archiveSymbol, version.id).path,
      memberId = memberId,
      lz10 = "auto",
    }
  end
  local function evolutionScreenLeaf(name, layer)
    local role = evolutionGraphics[layer]
    return {
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = evolutionMember(role.archiveSymbol, role.characters),
        palette = evolutionMember(role.paletteArchiveSymbol, role.palette),
        screen = evolutionMember(role.archiveSymbol, role.screen),
      },
      parameters = {
        transparentZero = true,
        backdrop = true,
        region = { x = 0, y = 0, widthTiles = 32, heightTiles = 24 },
        pixelsSha1 = true,
      },
      outputs = {
        image = { kind = "file", path = BattlePresentationCache.evolutionGraphicsPath(layer) },
      },
      size = "normal",
    }
  end
  families[#families + 1] = {
    name = "battle-evolution.particles",
    operation = "nitro.spl.particles",
    sources = {
      source = evolutionMember(
        BattlePresentationSources.EVOLUTION_PARTICLES.archiveSymbol,
        BattlePresentationSources.EVOLUTION_PARTICLES.memberId
      ),
    },
    parameters = {
      emitterCount = BattlePresentationSources.EVOLUTION_PARTICLES.emitterCount,
      shape = "plain",
    },
    outputs = {
      textures = {
        kind = "id",
        directory = "assets/generated/battle/evolution-particles-",
        suffix = ".g4im",
        minDigits = 0,
      },
    },
    size = "normal",
  }
  families[#families + 1] = evolutionScreenLeaf("battle-evolution.main", "main")
  families[#families + 1] = evolutionScreenLeaf("battle-evolution.sub", "sub")
  families[#families + 1] = evolutionScreenLeaf("battle-evolution.menu", "menu")
  local cursorSource = evolutionGraphics.cursor
  local function evolutionCursorLeaf(name, sequenceId, role)
    return {
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = evolutionMember(cursorSource.archiveSymbol, cursorSource.characters),
        palette = evolutionMember(cursorSource.archiveSymbol, cursorSource.palette),
        cells = evolutionMember(cursorSource.archiveSymbol, cursorSource.cell),
        animation = evolutionMember(cursorSource.archiveSymbol, cursorSource.animation),
      },
      parameters = {
        sequenceId = sequenceId,
        emptyCell = "transparent_pixel",
        pixelsSha1 = true,
      },
      outputs = {
        frames = {
          kind = "id",
          directory = "assets/generated/battle/evolution-cursor-" .. role .. "-",
          suffix = ".g4im",
          minDigits = 0,
        },
      },
      size = "normal",
    }
  end
  families[#families + 1] = evolutionCursorLeaf("battle-evolution.cursor-idle", cursorSource.sequences.idle, "idle")
  families[#families + 1] =
    evolutionCursorLeaf("battle-evolution.cursor-select", cursorSource.sequences.select, "select")
  families[#families + 1] = {
    name = "battle-evolution.text-palette",
    operation = "nitro.g2d.palette",
    sources = {
      palette = evolutionMember(
        BattlePresentationSources.EVOLUTION_MENU_TEXT_PALETTE.archiveSymbol,
        BattlePresentationSources.EVOLUTION_MENU_TEXT_PALETTE.memberId
      ),
    },
    parameters = { banks = { 0 } },
    outputs = {},
    size = "normal",
  }
  for _, family in ipairs(BattleGlobal.families(version)) do
    families[#families + 1] = family
  end
  return families
end

Battle.buildBattleGlobalFinalize = BattleGlobal.buildBattleGlobalFinalize

-- Explicit-audit helpers: the marker is self-read from the cache (payload
-- self-consistency is what an audit can prove; generation currency is the
-- native lookup's job), then the unchanged cache owner's reader walks the
-- payload. Returns true, or false plus a diagnostic.
local function auditReady(cacheFs, family, markerPath, isReady)
  local marker = cacheFs:read(markerPath)
  if type(marker) ~= "string" or marker == "" then
    return false, family .. " audit: marker is missing"
  end
  local ok, ready = pcall(isReady, cacheFs, marker)
  if not ok then
    return false, family .. " audit: " .. tostring(ready)
  end
  if ready == true then
    return true
  end
  return false, family .. " audit: cached payload is not ready"
end

local function auditSimple(_, family, run)
  local ok, result, diagnostic = pcall(run)
  if not ok then
    return false, family .. " audit: " .. tostring(result)
  end
  if result == true then
    return true
  end
  return false, diagnostic or (family .. " audit: cached payload is not ready")
end

local function validateBattlePresentation(cacheFs)
  return auditReady(
    cacheFs,
    "battle-presentation",
    BattlePresentationCache.markerPath(),
    BattlePresentationCache.isGlobalReady
  )
end

local function validateBattleScene(cacheFs, selector)
  local marker = cacheFs:read(BattlePresentationCache.sceneMarkerPath(selector.sceneKey))
  if type(marker) ~= "string" or marker == "" then
    return false, "battle-scene audit: marker is missing"
  end
  return auditSimple(cacheFs, "battle-scene", function()
    return BattlePresentationCache.isSceneReady(cacheFs, selector.sceneKey, marker) == true
  end)
end

local function validateBattleEffect(cacheFs, selector)
  return auditSimple(cacheFs, "battle-effect", function()
    local record = cacheFs:loadLua(BattlePresentationCache.effectPath(selector.effectKey))
    if type(record) ~= "table" then
      return false, "battle-effect audit: effect payload is missing"
    end
    local BattleAnimationSchema = require("libs.assets.src.battle.BattleAnimationSchema")
    if not pcall(BattleAnimationSchema.assertEffect, record) then
      return false, "battle-effect audit: effect payload is malformed"
    end
    if record.key ~= selector.effectKey then
      return false, "battle-effect audit: effect payload names another effect"
    end
    local marker = cacheFs:read(BattlePresentationCache.effectMarkerPath(selector.effectKey))
    if type(marker) ~= "string" or marker == "" then
      return false, "battle-effect audit: marker is missing"
    end
    return true
  end)
end

local function validateBattleTrainerPicture(cacheFs, selector)
  local semantic = selector.side .. ":" .. selector.classKey
  local marker = cacheFs:read(BattlePresentationCache.trainerPictureMarkerPath(semantic))
  if type(marker) ~= "string" or marker == "" then
    return false, "battle-trainer-picture audit: marker is missing"
  end
  return auditSimple(cacheFs, "battle-trainer-picture", function()
    return BattlePresentationCache.isTrainerPictureReady(cacheFs, semantic, marker) == true
  end)
end

local function validateBattleBall(cacheFs, selector)
  local semantic = "ball:" .. selector.itemKey
  local marker = cacheFs:read(BattlePresentationCache.ballMarkerPath(semantic))
  if type(marker) ~= "string" or marker == "" then
    return false, "battle-ball audit: marker is missing"
  end
  return auditSimple(cacheFs, "battle-ball", function()
    return BattlePresentationCache.isBallReady(cacheFs, semantic, marker) == true
  end)
end

local function validateBattleEvolution(cacheFs)
  return auditReady(
    cacheFs,
    "battle-evolution",
    BattlePresentationCache.evolutionMarkerPath(),
    BattlePresentationCache.isEvolutionReady
  )
end

local function validateBattleData(cacheFs)
  return auditReady(cacheFs, "battle-data", BattleDataCache.battleDataMarkerPath(), BattleDataCache.isBattleDataReady)
end

local function validateTrainers(cacheFs)
  return auditReady(cacheFs, "trainers", BattleDataCache.trainersMarkerPath(), BattleDataCache.isTrainersReady)
end

local function validateEncounters(cacheFs)
  return auditReady(cacheFs, "encounters", BattleDataCache.encountersMarkerPath(), BattleDataCache.isEncountersReady)
end

Battle.validators = {
  ["battle-presentation"] = validateBattlePresentation,
  ["battle-scene"] = validateBattleScene,
  ["battle-effect"] = validateBattleEffect,
  ["battle-trainer-picture"] = validateBattleTrainerPicture,
  ["battle-ball"] = validateBattleBall,
  ["battle-evolution"] = validateBattleEvolution,
  ["battle-data"] = validateBattleData,
  trainers = validateTrainers,
  encounters = validateEncounters,
}

return Battle
