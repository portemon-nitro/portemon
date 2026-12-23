-- Item + pokemon-care family source bindings for the production plan.
-- The items operation carries the catalog plus the compiled icon atlas
-- bundle (index, icon manifest, G4IM atlas and completion marker) over
-- NARC members, message banks and Lua-owned config tables.

local BattleSources = require("romdump.src.config.BattleSources")
local HgssArchives = require("romdump.src.config.HgssArchives")
local ItemAssetSchema = require("libs.assets.src.ItemAssetSchema")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemSources = require("romdump.src.config.ItemSources")
local MonSources = require("romdump.src.config.MonSources")
local MonCache = require("libs.assets.src.MonCache")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local PokemonCareAssetSchema = require("libs.assets.src.PokemonCareAssetSchema")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local PokemonCareSources = require("romdump.src.config.PokemonCareSources")
local SummarySources = require("romdump.src.config.SummarySources")
local charmap = require("romdump.src.catalog.hgss.charmap")

local Items = {}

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
    local value = source[nativeId]
    rows[#rows + 1] = { nativeId = nativeId, key = type(value) == "table" and value.move or value }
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

local function itemsParameters(version)
  local glyphs, controls = charmapRecords()
  local machineMoves = {}
  for index = 0, 99 do
    local row = ItemSources.machineMoves[index]
    machineMoves[#machineMoves + 1] = { index = index, move = row.move, nativeId = row.nativeId }
  end
  local ballIds = {}
  for nativeId in pairs(ItemSources.ballItemIds) do
    ballIds[#ballIds + 1] = nativeId
  end
  table.sort(ballIds)
  local johtoBallIds = {}
  for nativeId in pairs(ItemSources.johtoBallItemIds) do
    johtoBallIds[#johtoBallIds + 1] = nativeId
  end
  table.sort(johtoBallIds)
  local heldBindings = {}
  for itemKey, binding in pairs(BattleSources.heldItemBindings) do
    heldBindings[#heldBindings + 1] = { itemKey = itemKey, class = binding.key, nativeId = binding.params.nativeId }
  end
  table.sort(heldBindings, function(left, right)
    return left.itemKey < right.itemKey
  end)
  local moods = {}
  for key, mood in pairs(ItemSources.PARTY_MOOD_BY_KEY) do
    moods[#moods + 1] = { key = key, mood = mood }
  end
  table.sort(moods, function(left, right)
    return left.key < right.key
  end)
  local formChangeKeys = {}
  for key in pairs(ItemSources.PARTY_FORM_CHANGE_KEYS) do
    formChangeKeys[#formChangeKeys + 1] = key
  end
  table.sort(formChangeKeys)
  local pocketKeys = {}
  for pocketId = 0, 7 do
    pocketKeys[#pocketKeys + 1] = { id = pocketId, key = ItemSources.pocketKeys[pocketId] }
  end
  local pocketSpecs = {}
  for key, pocket in pairs(ItemAssetSchema.POCKETS) do
    pocketSpecs[#pocketSpecs + 1] = {
      key = key,
      nativeId = pocket.nativeId,
      capacity = pocket.capacity,
      maxQuantity = pocket.maxQuantity,
      ordering = pocket.ordering,
    }
  end
  table.sort(pocketSpecs, function(left, right)
    return left.nativeId < right.nativeId
  end)
  local dataMembers = {}
  for nativeId = 0, 536 do
    dataMembers[#dataMembers + 1] = { nativeId = nativeId, member = ItemSources.itemDataMember(nativeId) }
  end
  return {
    versionId = version.id,
    language = assert(ItemSources.versionLanguages[version.id]),
    messageBanks = ItemSources.messageBanks,
    messageCounts = ItemSources.messageCounts,
    pocketKeys = pocketKeys,
    machineRange = {
      firstTm = ItemSources.FIRST_TM,
      lastTm = ItemSources.LAST_TM,
      firstHm = ItemSources.FIRST_HM,
      lastHm = ItemSources.LAST_HM,
    },
    berryRange = { first = ItemSources.FIRST_BERRY, last = ItemSources.LAST_BERRY },
    mailRange = { first = ItemSources.FIRST_MAIL, last = ItemSources.LAST_MAIL },
    holdEffects = {
      friendshipUp = ItemSources.HOLD_EFFECT_FRIENDSHIP_UP,
      moneyUp = ItemSources.HOLD_EFFECT_MONEY_UP,
      noEvolve = ItemSources.HOLD_EFFECT_NO_EVOLVE,
    },
    fullRestoreId = ItemSources.FULL_RESTORE_ID,
    griseousOrbId = ItemSources.GRISEOUS_ORB_ID,
    plateRange = { first = ItemSources.FIRST_PLATE, last = ItemSources.LAST_PLATE },
    machineMoves = machineMoves,
    ballIds = ballIds,
    johtoBallIds = johtoBallIds,
    itemKeys = keyRows(ItemSources.itemKeys),
    typeKeys = keyRows(MonSources.typeKeys),
    heldBindings = heldBindings,
    moodByKey = moods,
    formChangeKeys = formChangeKeys,
    pocketSpecs = pocketSpecs,
    dataMembers = dataMembers,
    restoreSentinels = {
      hpAll = ItemSources.HP_RESTORE_ALL,
      hpHalf = ItemSources.HP_RESTORE_HALF,
      hpQuarter = ItemSources.HP_RESTORE_QTR,
      ppAll = ItemSources.PP_RESTORE_ALL,
    },
    bitfield = {
      offset = ItemSources.ITEM_DATA_BITFIELD_OFFSET,
      preventTossBit = ItemSources.ITEM_DATA_PREVENT_TOSS_BIT,
      selectableBit = ItemSources.ITEM_DATA_SELECTABLE_BIT,
      fieldPocketShift = ItemSources.ITEM_DATA_FIELD_POCKET_SHIFT,
      fieldPocketMask = ItemSources.ITEM_DATA_FIELD_POCKET_MASK,
      battlePocketShift = ItemSources.ITEM_DATA_BATTLE_POCKET_SHIFT,
      battlePocketMask = ItemSources.ITEM_DATA_BATTLE_POCKET_MASK,
    },
    layout = {
      size = ItemSources.ITEM_DATA_SIZE,
      holdEffectOffset = ItemSources.ITEM_DATA_HOLD_EFFECT_OFFSET,
      battleUseFuncOffset = ItemSources.ITEM_DATA_BATTLE_USE_FUNC_OFFSET,
      partyUseOffset = ItemSources.ITEM_DATA_PARTY_USE_OFFSET,
      partyParamOffset = ItemSources.ITEM_DATA_PARTY_PARAM_OFFSET,
    },
    charmap = {
      version = require("romdump.src.config.FieldMessages").charmapVersion,
      glyphs = glyphs,
      controlNames = controls,
    },
    provenanceRepo = ItemSources.provenance.repo,
    iconGraphics = (function()
      local rows = {}
      for nativeId = 0, 536 do
        local graphics = assert(ItemSources.iconGraphics[nativeId], "every item carries icon graphics")
        rows[#rows + 1] = { nativeId = nativeId, ncgr = graphics.ncgr, nclr = graphics.nclr }
      end
      return rows
    end)(),
  }
end

local function careParameters()
  local glyphs, controls = charmapRecords()
  local formMembers = {}
  for speciesId = PokemonCareSources.tutorLearnsets.firstSpecies, PokemonCareSources.tutorLearnsets.lastSpecies do
    if MonSources.speciesKeys[speciesId] ~= nil then
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        formMembers[#formMembers + 1] = {
          speciesId = speciesId,
          form = form,
          member = MonSources.resolvePersonalMember(speciesId, form),
        }
      end
    end
  end
  table.sort(formMembers, function(left, right)
    if left.speciesId ~= right.speciesId then
      return left.speciesId < right.speciesId
    end
    return left.form < right.form
  end)
  local languages = {}
  for id, name in pairs(PokemonCareSources.tradeLanguages) do
    languages[#languages + 1] = { id = id, name = name }
  end
  table.sort(languages, function(left, right)
    return left.id < right.id
  end)
  local npcNames = {}
  for _, name in pairs(PokemonCareSources.tutorNpcNames) do
    npcNames[#npcNames + 1] = name
  end
  table.sort(npcNames)
  return {
    eggSpecies = {
      entrySize = PokemonCareSources.eggSpeciesSource.entrySize,
      firstSpecies = PokemonCareSources.eggSpeciesSource.firstSpecies,
      lastSpecies = PokemonCareSources.eggSpeciesSource.lastSpecies,
    },
    eggMoves = {
      memberId = PokemonCareSources.eggMoveSource.memberId,
      headerBase = PokemonCareSources.eggMoveSource.headerBase,
      scanLimit = PokemonCareSources.eggMoveSource.scanLimit,
      maxMoves = PokemonCareSources.eggMoveSource.maxMoves,
    },
    tradeTable = {
      count = PokemonCareSources.tradeTable.count,
      entrySize = PokemonCareSources.tradeTable.entrySize,
    },
    tradeMessages = {
      memberId = PokemonCareSources.tradeMessages.memberId,
      otNameOffset = PokemonCareSources.tradeMessages.otNameOffset,
    },
    tutorMoves = PokemonCareSources.tutorMoves,
    tutorNpcNames = npcNames,
    tutorLearnsets = {
      entrySize = PokemonCareSources.tutorLearnsets.entrySize,
      speciesCount = PokemonCareSources.tutorLearnsets.speciesCount,
      firstSpecies = PokemonCareSources.tutorLearnsets.firstSpecies,
      lastSpecies = PokemonCareSources.tutorLearnsets.lastSpecies,
      eggSpecies = PokemonCareSources.tutorLearnsets.eggSpecies,
      badEggSpecies = PokemonCareSources.tutorLearnsets.badEggSpecies,
      lastFormSpecies = PokemonCareSources.tutorLearnsets.lastFormSpecies,
    },
    tradeLanguages = languages,
    incenseRows = PokemonCareSources.incenseRows,
    speciesKeys = keyRows(MonSources.speciesKeys),
    moveKeys = keyRows(MonSources.moveKeys),
    itemKeys = keyRows(ItemSources.itemKeys),
    formMembers = formMembers,
    charmap = {
      version = require("romdump.src.config.FieldMessages").charmapVersion,
      glyphs = glyphs,
      controlNames = controls,
    },
  }
end

-- Pokemon-care presentation recipe: Lua-owned composition over generic
-- operations. Screen/animation/SPL/model/message leaves render the hatch,
-- trade and reminder visuals and project the facts (geometry, frame
-- timings, emitter records, message words, picture-height bytes, the static
-- balloon descriptor) that buildPokemonCareFinalize consumes to assemble
-- the three manifests and the one family marker emitted by the
-- emit.bundle root. The catalog leaf stays the native hgss.pokemon_care
-- operation; its result projection carries the catalog table solely so the
-- finalize builder can reproduce the preserved marker hash.
local CARE_HEIGHT_CHUNK = 128

local function careHeightEntries(version)
  local archives = {
    [MonSources.PICTURE_HEIGHT_NARC] = HgssArchives.resolve(MonSources.PICTURE_HEIGHT_NARC, version.id).path,
    [MonSources.PICTURE_HEIGHT_OTHER_NARC] = HgssArchives.resolve(MonSources.PICTURE_HEIGHT_OTHER_NARC, version.id).path,
  }
  local facing = PokemonCareSources.tradePicture.facing
  local entries = {}
  for speciesId = 1, MonSources.MAX_SPECIES do
    local speciesKey = assert(MonSources.speciesKeys[speciesId], "every species carries its key")
    for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
      for _, gender in ipairs({ "male", "female" }) do
        local symbol, memberId = MonSources.pictureHeightIds(speciesId, gender, facing, form)
        entries[#entries + 1] = {
          role = "h" .. tostring(#entries),
          selector = MonCache.portraitSelector(speciesKey, form, gender, false),
          path = assert(archives[symbol], "picture heights read a known archive"),
          memberId = memberId,
        }
      end
    end
  end
  return entries
end

local function careHeightLeafName(chunkIndex)
  return "pokemon-care.heights-" .. tostring(chunkIndex)
end

local function careTradeLayerLeafName(phase, layerIndex, variant)
  local name = "pokemon-care.trade-" .. phase .. "-" .. tostring(layerIndex)
  if variant ~= nil then
    name = name .. "-" .. variant
  end
  return name
end

local function careTradeRole(phase, layerIndex)
  return phase .. "-" .. tostring(layerIndex)
end

local function careTradeLoads(layerSource, variant)
  local loads = {}
  for _, load in ipairs(layerSource.paletteLoads or {}) do
    local source = load.source
    if source == "timeOfDay" then
      local offsets = assert(layerSource.paletteOffsets, "a time-of-day load names its offsets")
      source = assert(assert(offsets[variant], "a time-of-day load names its variant")) / 2
    end
    loads[#loads + 1] = {
      source = source,
      colors = load.colors,
      dest = load.firstColor or 0,
    }
  end
  return loads
end

local function careMessageCharmap()
  local glyphs = {}
  for code, text in pairs(charmap.glyphs) do
    glyphs[#glyphs + 1] = { id = code, value = text }
  end
  table.sort(glyphs, function(left, right)
    return left.id < right.id
  end)
  local controls = {}
  for code, name in pairs(FieldMessageText.controlNames) do
    controls[#controls + 1] = { id = code, value = name }
  end
  table.sort(controls, function(left, right)
    return left.id < right.id
  end)
  return { schema = 1, glyphs = glyphs, controlNames = controls }
end

local function carePresentationFamilies(version)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(path, memberId)
    return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
  end
  local function resolve(symbol)
    return HgssArchives.resolve(symbol, version.id)
  end
  local messagesPath = resolve(PokemonCareSources.hatchMessages.alias).path

  local function screenFamily(name, archivePath, charId, paletteId, screenId, outputPath, parameters, indicesPath)
    local params = { transparentZero = true, backdrop = false }
    for key, value in pairs(parameters or {}) do
      params[key] = value
    end
    local outputs = { image = { kind = "file", path = outputPath } }
    if indicesPath ~= nil then
      outputs.indices = { kind = "file", path = indicesPath }
    end
    add({
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(archivePath, charId),
        palette = member(archivePath, paletteId),
        screen = member(archivePath, screenId),
      },
      parameters = params,
      outputs = outputs,
      size = "normal",
    })
  end

  local function animationFamily(name, archivePath, group, sequenceId, directory, emptyCell)
    local parameters = { sequenceId = sequenceId, paletteOverride = group.paletteBank }
    if emptyCell then
      parameters.emptyCell = "transparent_pixel"
    end
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(archivePath, group.char),
        palette = member(archivePath, group.palette),
        cells = member(archivePath, group.cell),
        animation = member(archivePath, group.anim),
      },
      parameters = parameters,
      outputs = {
        frames = { kind = "id", directory = directory, suffix = ".g4im", minDigits = 1 },
      },
      size = "normal",
    })
  end

  local function messageFamily(name, bankId, messageIds)
    add({
      name = name,
      operation = "hgss.message_entries",
      sources = { archive = member(messagesPath, bankId) },
      parameters = {
        messageIds = messageIds,
        charmapVersion = require("romdump.src.config.FieldMessages").charmapVersion,
        charmap = careMessageCharmap(),
      },
      outputs = {},
      size = "normal",
    })
  end

  -- Hatch presentation leaves.
  local hatchArt = PokemonCareSources.hatchArt
  local hatchPath = resolve(hatchArt.alias).path
  screenFamily(
    "pokemon-care.hatch-background",
    hatchPath,
    hatchArt.background.char,
    hatchArt.background.palette,
    hatchArt.background.screen,
    PokemonCareCache.hatchDir() .. "/background-0.g4im"
  )
  animationFamily(
    "pokemon-care.hatch-egg",
    hatchPath,
    hatchArt.egg,
    hatchArt.egg.sequence,
    PokemonCareCache.hatchDir() .. "/egg-",
    false
  )
  animationFamily(
    "pokemon-care.hatch-bars",
    hatchPath,
    hatchArt.bars,
    hatchArt.bars.sequence,
    PokemonCareCache.hatchDir() .. "/bars-",
    false
  )
  local hatchParticles = PokemonCareSources.hatchParticles
  local particlesPath = resolve(hatchParticles.alias).path
  for _, variant in ipairs({ "egg", "manaphy" }) do
    add({
      name = "pokemon-care.hatch-particles-" .. variant,
      operation = "nitro.spl.particles",
      sources = { source = member(particlesPath, hatchParticles[variant].member) },
      parameters = {},
      outputs = {
        textures = {
          kind = "id",
          directory = string.format("%s/particle-%s-", PokemonCareCache.hatchDir(), variant),
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  messageFamily("pokemon-care.hatch-messages", PokemonCareSources.hatchMessages.memberId, { 0, 1, 2, 3 })

  -- Hatch touch-screen leaves (schema v3): sub screens, cursor clips,
  -- window/answer palettes, and the species picture tracks.
  local hatchSub = PokemonCareSources.hatchSub
  local hatchSubPath = resolve(hatchSub.alias).path
  screenFamily(
    "pokemon-care.hatch-sub-background",
    hatchSubPath,
    hatchSub.character,
    hatchSub.palette,
    hatchSub.backScreen,
    PokemonCareCache.hatchDir() .. "/sub-background.g4im"
  )
  screenFamily(
    "pokemon-care.hatch-sub-overlay",
    hatchSubPath,
    hatchSub.character,
    hatchSub.palette,
    hatchSub.overlayScreen,
    PokemonCareCache.hatchDir() .. "/sub-overlay.g4im"
  )
  local hatchCursorGroup = {
    char = hatchSub.cursorCharacter,
    palette = hatchSub.cursorPalette,
    cell = hatchSub.cursorCell,
    anim = hatchSub.cursorAnimation,
    paletteBank = 0,
  }
  animationFamily(
    "pokemon-care.hatch-cursor-idle",
    hatchSubPath,
    hatchCursorGroup,
    hatchSub.idleSequence,
    PokemonCareCache.hatchDir() .. "/cursor-idle-",
    true
  )
  animationFamily(
    "pokemon-care.hatch-cursor-press",
    hatchSubPath,
    hatchCursorGroup,
    hatchSub.pressSequence,
    PokemonCareCache.hatchDir() .. "/cursor-press-",
    true
  )
  local function hatchPaletteLeaf(name, source)
    local fontPath = resolve(source.archive.alias).path
    local entries = {}
    for index = 0, source.count - 1 do
      entries[#entries + 1] = index
    end
    add({
      name = name,
      operation = "nitro.g2d.palette",
      sources = { palette = member(fontPath, source.memberId) },
      parameters = { banks = { 0 }, entries = entries },
      outputs = {},
      size = "normal",
    })
  end
  hatchPaletteLeaf("pokemon-care.hatch-window-palette", PokemonCareSources.hatchWindowPalette)
  hatchPaletteLeaf("pokemon-care.hatch-answer-palette", PokemonCareSources.hatchAnswerPalette)
  local hatchPictureSelections = {}
  for speciesId = 1, MonSources.MAX_SPECIES do
    hatchPictureSelections[#hatchPictureSelections + 1] =
      { key = assert(MonSources.speciesKeys[speciesId]), species = speciesId }
  end
  add({
    name = "pokemon-care.hatch-pictures",
    operation = "nitro.g2d.picture_tracks",
    sources = {
      metadata = { kind = "rom_file", path = SummarySources.archives.metadata.path },
      motion = { kind = "rom_file", path = SummarySources.archives.motion.path },
    },
    parameters = { selections = hatchPictureSelections, projectScript = true, projectHeaders = true },
    outputs = {},
    size = "normal",
  })

  -- Trade presentation leaves.
  local tradePath = resolve(PokemonCareSources.tradeArt.alias).path
  for _, phase in ipairs(PokemonCareSources.tradePhaseOrder) do
    local scene = assert(PokemonCareSources.tradeScenes[phase])
    for layerIndex, layerSource in ipairs(scene.layers) do
      local role = careTradeRole(phase, layerIndex)
      local parameters = {}
      if layerSource.affine == true then
        parameters.entryBytes = 1
      end
      if layerSource.link == true then
        -- The link layer publishes only its pixel indices: the source
        -- never loads a palette into it, so the cleared-slot palette
        -- member rides along as a decode source for the indices render.
        add({
          name = careTradeLayerLeafName(phase, layerIndex),
          operation = "nitro.g2d.screen",
          sources = {
            character = member(tradePath, layerSource.char),
            palette = member(tradePath, 6),
            screen = member(tradePath, layerSource.screen),
          },
          parameters = { transparentZero = true, backdrop = false },
          outputs = {
            image = { kind = "file", path = string.format("%s/%s-link.g4im", PokemonCareCache.tradeDir(), role) },
            indices = { kind = "file", path = PokemonCareCache.tradeIndexPath(role) },
          },
          size = "normal",
        })
      elseif layerSource.paletteOffsets ~= nil then
        for _, variant in ipairs(PokemonCareSources.tradeBackdropNames) do
          assert(layerSource.paletteOffsets[variant] ~= nil, "every backdrop variant names its offset")
          local variantParameters = {}
          for key, value in pairs(parameters) do
            variantParameters[key] = value
          end
          local loads = careTradeLoads(layerSource, variant)
          if #loads > 0 then
            variantParameters.paletteLoads = loads
          end
          local indicesPath = nil
          screenFamily(
            careTradeLayerLeafName(phase, layerIndex, variant),
            tradePath,
            layerSource.char,
            layerSource.palette,
            layerSource.screen,
            string.format("%s/%s-%s.g4im", PokemonCareCache.tradeDir(), role, variant),
            variantParameters,
            indicesPath
          )
        end
      else
        local loads = careTradeLoads(layerSource, nil)
        if #loads > 0 then
          parameters.paletteLoads = loads
        end
        local indicesPath = nil
        screenFamily(
          careTradeLayerLeafName(phase, layerIndex),
          tradePath,
          layerSource.char,
          layerSource.palette,
          layerSource.screen,
          string.format("%s/%s.g4im", PokemonCareCache.tradeDir(), role),
          parameters,
          indicesPath
        )
      end
    end
  end
  local effectSheet = PokemonCareSources.tradeSprites.effect
  for _, sequenceNo in ipairs(effectSheet.sequences) do
    animationFamily(
      "pokemon-care.trade-sprites-effect-" .. tostring(sequenceNo),
      tradePath,
      effectSheet,
      sequenceNo,
      string.format("%s/effect-%d-", PokemonCareCache.tradeDir(), sequenceNo),
      true
    )
  end
  local streakSheet = PokemonCareSources.tradeSprites.streak
  for _, sequenceNo in ipairs(streakSheet.sequences) do
    animationFamily(
      "pokemon-care.trade-sprites-streak-" .. tostring(sequenceNo),
      tradePath,
      streakSheet,
      sequenceNo,
      string.format("%s/streak-%d-", PokemonCareCache.tradeDir(), sequenceNo),
      true
    )
  end
  add({
    name = "pokemon-care.trade-balloon",
    operation = "nitro.g3d.model",
    sources = { model = member(tradePath, PokemonCareSources.tradeArt.balloonMember) },
    parameters = {
      key = "trade-balloon",
      archiveAlias = PokemonCareSources.tradeArt.alias,
      memberId = PokemonCareSources.tradeArt.balloonMember,
      clips = {},
      static = true,
    },
    outputs = {
      geometryBanks = {
        kind = "key",
        directory = PokemonCareCache.tradeDir() .. "/geometry/",
        suffix = ".g4gx",
      },
      textureBanks = {
        kind = "key",
        directory = PokemonCareCache.tradeDir() .. "/textures/",
        suffix = ".g4tx",
      },
    },
    size = "heavy",
  })
  messageFamily("pokemon-care.trade-messages", PokemonCareSources.tradeSequenceMessages.memberId, { 0, 1, 2, 3 })

  -- Picture-height values, chunked under the source-facts selection cap.
  local heightEntries = careHeightEntries(version)
  for chunkStart = 1, #heightEntries, CARE_HEIGHT_CHUNK do
    local selections = {}
    for offset = 0, CARE_HEIGHT_CHUNK - 1 do
      local entry = heightEntries[chunkStart + offset]
      if entry == nil then
        break
      end
      selections[#selections + 1] = {
        role = entry.role,
        source = member(entry.path, entry.memberId),
        values = true,
      }
    end
    add({
      name = careHeightLeafName(math.floor((chunkStart - 1) / CARE_HEIGHT_CHUNK)),
      operation = "hgss.source_facts",
      sources = {},
      parameters = { facts = selections, maxValueBytes = CARE_HEIGHT_CHUNK },
      outputs = {},
      size = "normal",
    })
  end

  -- Reminder presentation leaves.
  local relearnerArt = PokemonCareSources.relearnerArt
  local reminderPath = resolve(relearnerArt.alias).path
  for _, surface in ipairs({ "main", "sub", "buttons" }) do
    local source = relearnerArt[surface]
    screenFamily(
      "pokemon-care.reminder-" .. surface,
      reminderPath,
      source.char,
      source.palette,
      source.screen,
      PokemonCareCache.reminderDir() .. "/reminder-" .. surface .. ".g4im"
    )
  end
  local scrollArrows = relearnerArt.scrollArrows
  for _, direction in ipairs({ "up", "down" }) do
    animationFamily("pokemon-care.reminder-arrow-" .. direction, reminderPath, {
      char = scrollArrows.char,
      palette = scrollArrows.palette,
      cell = scrollArrows.cell,
      anim = scrollArrows.animation,
    }, scrollArrows.sequences[direction], PokemonCareCache.reminderDir() .. "/reminder-arrow-" .. direction .. "-")
  end
  local reminderIds = {}
  local reminderSeen = {}
  local function addReminderId(messageId)
    if not reminderSeen[messageId] then
      reminderSeen[messageId] = true
      reminderIds[#reminderIds + 1] = messageId
    end
  end
  local reminderMessages = PokemonCareSources.relearnerMessages
  for _, column in ipairs({ "tutor", "relearn" }) do
    local range = assert(reminderMessages.columns[column])
    for messageId = range.first, range.last do
      addReminderId(messageId)
    end
  end
  for _, messageId in pairs(reminderMessages.labels) do
    addReminderId(messageId)
  end
  table.sort(reminderIds)
  messageFamily("pokemon-care.reminder-messages", reminderMessages.memberId, reminderIds)

  add({
    name = "pokemon-care",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      hatch = { kind = "file", path = PokemonCareCache.hatchManifestPath() },
      trade = { kind = "file", path = PokemonCareCache.tradeManifestPath() },
      reminder = { kind = "file", path = PokemonCareCache.reminderManifestPath() },
      marker = { kind = "file", path = PokemonCareCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function careLiteral(value)
  local valueType = type(value)
  if valueType == "boolean" or valueType == "number" or valueType == "string" then
    return { kind = valueType, value = value }
  end
  assert(valueType == "table", "care finalize contains an unsupported literal value")
  local keys = {}
  for key in pairs(value) do
    assert(type(key) == "number" or type(key) == "string", "care finalize has an unsupported table key")
    keys[#keys + 1] = key
  end
  table.sort(keys, function(left, right)
    if type(left) ~= type(right) then
      return type(left) == "number"
    end
    return left < right
  end)
  local entries = {}
  for _, key in ipairs(keys) do
    local keyType = type(key)
    entries[#entries + 1] = {
      key = { kind = keyType, value = key },
      value = careLiteral(value[key]),
    }
  end
  return { kind = "table", entries = entries }
end

local function careCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, entry in pairs(value) do
    result[key] = careCopy(entry)
  end
  return result
end

-- Decodes one normalized message word stream (the message_entries
-- projection) into token records mirroring the field tokenizer kinds.
local function careTokenize(words)
  local tokens = {}
  local index = 1
  while index <= #words do
    local word = words[index]
    if word == 0xFFFF then
      local kind = assert(words[index + 1], "care message token is truncated")
      if kind == 1 then
        tokens[#tokens + 1] = { kind = "eos" }
        index = index + 2
      elseif kind == 2 then
        tokens[#tokens + 1] = { kind = "line_break" }
        index = index + 2
      elseif kind == 3 then
        tokens[#tokens + 1] = { kind = "prompt_break" }
        index = index + 2
      elseif kind == 4 then
        tokens[#tokens + 1] = { kind = "page_break" }
        index = index + 2
      elseif kind == 5 then
        local control = assert(words[index + 2], "care message control is truncated")
        local argumentCount = assert(words[index + 3], "care message control is truncated")
        local args = {}
        for offset = 1, argumentCount do
          args[offset] = assert(words[index + 3 + offset], "care message control argument is truncated")
        end
        tokens[#tokens + 1] = {
          kind = FieldMessageText.controlKind(control),
          control = control,
          name = FieldMessageText.controlName(control),
          args = args,
        }
        index = index + 4 + argumentCount
      elseif kind == 6 then
        local length = assert(words[index + 2], "care message trainer name is truncated")
        tokens[#tokens + 1] = { kind = "substitution", control = FieldMessageText.TRNAME, name = "TRNAME", args = {} }
        index = index + 3 + length
      elseif kind == 7 then
        tokens[#tokens + 1] = {
          kind = "unsupported_control",
          control = assert(words[index + 2], "care message control is truncated"),
          args = {},
        }
        index = index + 3
      else
        error("care message token kind is unknown: " .. tostring(kind))
      end
    else
      local text = charmap.glyphs[word]
      assert(text ~= nil, "care message glyph is absent from the charmap")
      tokens[#tokens + 1] = { kind = "glyph", code = word, text = text }
      index = index + 1
    end
  end
  return tokens
end

local CARE_REMINDER_MON_MARKER = "{mon}"
local CARE_REMINDER_MOVE_MARKER = "{move}"
local CARE_REMINDER_MOVE_CONTROLS = { [0x0106] = true, [0x0107] = true }

local function careLowerLine(tokens, messageId, markerFor, allowEmpty, isReminder)
  local pieces = {}
  local align = nil
  for _, token in ipairs(tokens) do
    if token.kind == "substitution" then
      local marker = markerFor(token)
      assert(marker ~= nil, "care message line carries an unsupported substitution")
      pieces[#pieces + 1] = marker
    elseif token.kind == "glyph" then
      pieces[#pieces + 1] = assert(token.text)
    elseif token.kind == "line_break" then
      pieces[#pieces + 1] = "\n"
    elseif token.kind == "eos" then
      break
    elseif token.kind == "focus_indicator" then
      -- The source's own end-of-line prompt marker; the compiled line
      -- keeps only its printable text.
    elseif isReminder and token.kind == "prompt_break" then
      -- The source's scrolling prompt closes a paragraph; the application
      -- prints one window's worth of text per state, so it starts a new line.
      pieces[#pieces + 1] = "\n"
    elseif isReminder and (token.kind == "pause" or token.kind == "wait" or token.kind == "printer_callback") then
      -- The source's own print pacing; the compiled text carries no timing controls.
    elseif token.control == FieldMessageText.ALN_CENTER then
      align = "center"
    elseif token.control == FieldMessageText.ALN_RIGHT then
      align = "right"
    else
      error("care message line carries an unsupported token: " .. tostring(token.kind))
    end
  end
  local text = table.concat(pieces):gsub("\n+$", "")
  if text:match("^%s*$") ~= nil then
    if allowEmpty then
      return nil
    end
    error("care message line prints nothing: " .. tostring(messageId))
  end
  local line = { id = messageId, text = text }
  if align ~= nil then
    line.align = align
  end
  return line
end

local function careTradeMarker(token)
  if token.name ~= "STRVAR_1" or type(token.control) ~= "number" then
    return nil
  end
  local field = token.control - FieldMessageText.STRVAR_1
  local buffer = token.args and token.args[1] or nil
  if field == 0 and buffer == 0 then
    return "{sent}"
  elseif field == 0 and buffer == 1 then
    return "{received}"
  elseif field == 3 and buffer == 2 then
    return "{player}"
  end
  return nil
end

local function careReminderMarker(token)
  if token.name == "STRVAR_1" and token.control == 0x0101 then
    return CARE_REMINDER_MON_MARKER
  elseif token.name == "STRVAR_1" and CARE_REMINDER_MOVE_CONTROLS[token.control] then
    return CARE_REMINDER_MOVE_MARKER
  elseif token.name == "STRVAR_1" and token.control == 0x0134 then
    return "{number}"
  end
  return nil
end

-- Ordered pokemon-care presentation leaf family names (catalog first),
-- generated from the same source tables as the recipe families.
function Items.careLeafNames(version)
  local names = { "pokemon-care.catalog" }
  for _, family in ipairs(carePresentationFamilies(version)) do
    if family.name ~= "pokemon-care" then
      names[#names + 1] = family.name
    end
  end
  return names
end

-- Builds the pokemon-care emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed metadata;
-- `romSha1` is the verified source identity from the frozen profile. The
-- catalog projection is consumed here for the marker hash and discarded.
function Items.buildPokemonCareFinalize(results, romSha1, version)
  local Hashing = require("romdump.src.build.Hashing")
  local function result(name)
    return assert(results[name], "pokemon-care finalize needs adopted results for " .. name)
  end
  local function screenRecord(leafName, expectedPath)
    local metadata = result(leafName)
    assert(metadata.path == expectedPath, "care screen result path does not match its binding: " .. leafName)
    return { image = metadata.path, width = metadata.width, height = metadata.height }
  end
  local function frameGroup(leafName, blankable)
    local metadata = result(leafName)
    local frames = {}
    for index, frame in ipairs(metadata.frames) do
      if blankable and frame.emptyCell then
        frames[index] = { blank = true, durationTicks = frame.duration }
      else
        frames[index] = {
          image = frame.path,
          width = frame.width,
          height = frame.height,
          durationTicks = frame.duration,
        }
      end
    end
    return { frames = frames }
  end
  local function messageLines(leafName)
    local byId = {}
    for _, entry in ipairs(result(leafName).entries) do
      byId[entry.id] = entry
    end
    return byId
  end
  local function lower(byId, messageId, markerFor, allowEmpty, isReminder)
    local entry = byId[messageId]
    if entry == nil then
      if allowEmpty then
        return nil
      end
      error("care message entry is absent: " .. tostring(messageId))
    end
    local ok, line =
      pcall(careLowerLine, careTokenize(entry.tokens), messageId, markerFor, allowEmpty, isReminder == true)
    if not ok then
      if allowEmpty then
        return nil
      end
      error(line, 0)
    end
    return line
  end

  local heightValues = {}
  local versionTable = version or { id = "heartgold" }
  for _, entry in ipairs(careHeightEntries(versionTable)) do
    local chunkName = careHeightLeafName(math.floor((tonumber(entry.role:sub(2)) or 0) / CARE_HEIGHT_CHUNK))
    local metadata = result(chunkName)
    for _, fact in ipairs(metadata.facts) do
      if fact.role == entry.role then
        heightValues[entry.role] = fact.values
        break
      end
    end
  end
  local heights = {}
  for _, entry in ipairs(careHeightEntries(versionTable)) do
    local values = heightValues[entry.role]
    assert(values ~= nil, "trade picture height fact is absent: " .. entry.role)
    if #values == 1 then
      heights[entry.selector] = values[1]
    elseif #values ~= 0 then
      error("trade picture height member carries at most one byte: " .. entry.role)
    end
  end
  local hatchWindow = PokemonCareSources.hatchWindow
  local hatchParticles = {}
  for _, variant in ipairs({ "egg", "manaphy" }) do
    local metadata = result("pokemon-care.hatch-particles-" .. variant)
    hatchParticles[variant] = { emitters = metadata.emitters, textures = metadata.textures }
  end
  local function hatchFrameGroup(leafName)
    local metadata = result(leafName)
    local frames = {}
    for index, frame in ipairs(metadata.frames) do
      frames[index] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.originX or 0,
        offsetY = frame.originY or 0,
        durationTicks = frame.duration,
      }
    end
    return { frames = frames }
  end
  local hatchPlayback = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }
  local function hatchClip(leafName)
    local metadata = result(leafName)
    local frames = {}
    local totalTicks = 0
    for _, frame in ipairs(metadata.frames) do
      if not frame.emptyCell then
        frames[#frames + 1] = {
          image = frame.path,
          width = frame.width,
          height = frame.height,
          offsetX = frame.originX or 0,
          offsetY = frame.originY or 0,
          durationTicks = frame.duration,
        }
        totalTicks = totalTicks + frame.duration
      end
    end
    return {
      playback = assert(hatchPlayback[metadata.playMode], "hatch cursor play mode is unsupported"),
      loopFrom = assert(metadata.loopStartFrameIdx, "hatch cursor loop origin is missing") + 1,
      totalTicks = totalTicks,
      frames = frames,
    }
  end
  local function hatchPaletteColors(leafName, count)
    local entries = assert(result(leafName).entries, "hatch palette entries are missing: " .. leafName)
    assert(#entries == count, "hatch palette entry count disagrees: " .. leafName)
    local colors = {}
    for position, entry in ipairs(entries) do
      colors[position - 1] = { r = entry.r, g = entry.g, b = entry.b }
    end
    return colors
  end
  local function hatchColorTriple(colors, foreground, shadow, background)
    return {
      foreground = assert(colors[foreground], "hatch palette carries its foreground slot"),
      shadow = assert(colors[shadow], "hatch palette carries its shadow slot"),
      background = assert(colors[background], "hatch palette carries its background slot"),
    }
  end
  local hatchWindowPalette =
    hatchPaletteColors("pokemon-care.hatch-window-palette", PokemonCareSources.hatchWindowPalette.count)
  local hatchAnswerPalette =
    hatchPaletteColors("pokemon-care.hatch-answer-palette", PokemonCareSources.hatchAnswerPalette.count)
  local hatchEntryById = {}
  for _, entry in ipairs(result("pokemon-care.hatch-messages").entries) do
    hatchEntryById[entry.id] = entry
  end
  local function hatchText(key)
    local id = assert(PokemonCareSources.hatchMessages[key], "hatch message role has an id: " .. key)
    local entry = assert(hatchEntryById[id], "hatch message projection carries " .. key)
    return { id = id, tokens = careTokenize(entry.tokens) }
  end
  local hatchPictureTracks = result("pokemon-care.hatch-pictures")
  local hatchAnimations = {}
  local hatchMotionSpecies = {}
  for _, track in ipairs(hatchPictureTracks.tracks) do
    local script = assert(track.frontScript, "hatch picture track carries its front script: " .. track.key)
    local steps = {}
    for index, step in ipairs(script.steps) do
      steps[index] = { next = step.next, duration = step.duration, xOffset = step.xOffset }
    end
    hatchAnimations[track.key] = { cryDelay = script.cryDelay, steps = steps }
    local header = assert(track.frontHeader, "hatch picture track carries its front header: " .. track.key)
    hatchMotionSpecies[track.key] = {
      program = header.programId,
      delay = header.delay,
      totalTicks = header.totalTicks,
    }
  end
  local hatchMotionPrograms = {}
  for _, program in ipairs(hatchPictureTracks.headerPrograms or {}) do
    local samples = {}
    for index, sample in ipairs(program.samples) do
      local record = {
        durationTicks = sample.durationTicks,
        dx = sample.offsetX,
        dy = sample.offsetY,
        scaleX = sample.scaleX,
        scaleY = sample.scaleY,
        rotationTurns = sample.rotationTurns,
        visible = sample.visible,
      }
      if sample.paletteBlend ~= nil then
        record.paletteBlend = sample.paletteBlend
      end
      samples[index] = record
    end
    hatchMotionPrograms[program.programId] = { samples = samples }
  end
  local hatchSubWindows = PokemonCareSources.hatchSubWindows
  local hatch = {
    schema = PokemonCareAssetSchema.HATCH_SCHEMA,
    background = screenRecord("pokemon-care.hatch-background", PokemonCareCache.hatchDir() .. "/background-0.g4im"),
    window = {
      x = hatchWindow.x * 8,
      y = hatchWindow.y * 8,
      width = hatchWindow.width * 8,
      height = hatchWindow.height * 8,
    },
    egg = hatchFrameGroup("pokemon-care.hatch-egg"),
    bars = hatchFrameGroup("pokemon-care.hatch-bars"),
    sub = {
      background = screenRecord(
        "pokemon-care.hatch-sub-background",
        PokemonCareCache.hatchDir() .. "/sub-background.g4im"
      ),
      overlay = screenRecord("pokemon-care.hatch-sub-overlay", PokemonCareCache.hatchDir() .. "/sub-overlay.g4im"),
      windows = {
        yes = {
          x = hatchSubWindows.yes.x * 8,
          y = hatchSubWindows.yes.y * 8,
          width = hatchSubWindows.yes.width * 8,
          height = hatchSubWindows.yes.height * 8,
        },
        no = {
          x = hatchSubWindows.no.x * 8,
          y = hatchSubWindows.no.y * 8,
          width = hatchSubWindows.no.width * 8,
          height = hatchSubWindows.no.height * 8,
        },
      },
      cursor = {
        idle = hatchClip("pokemon-care.hatch-cursor-idle"),
        press = hatchClip("pokemon-care.hatch-cursor-press"),
      },
    },
    texts = {
      hatched = hatchText("hatched"),
      nicknameQuestion = hatchText("nicknameQuestion"),
      yes = hatchText("yes"),
      no = hatchText("no"),
    },
    textColors = {
      window = hatchColorTriple(hatchWindowPalette, 1, 2, 15),
      answer = hatchColorTriple(hatchAnswerPalette, 1, 2, 0),
    },
    pictures = {
      heights = heights,
      animations = hatchAnimations,
      motion = { species = hatchMotionSpecies, programs = hatchMotionPrograms },
    },
    particles = hatchParticles,
  }
  local hatchValid, hatchErr = pcall(PokemonCareAssetSchema.assertHatchManifest, hatch)
  assert(hatchValid, "care hatch manifest violates its contract: " .. tostring(hatchErr))

  local scenes = {}
  for _, phase in ipairs(PokemonCareSources.tradePhaseOrder) do
    local scene = assert(PokemonCareSources.tradeScenes[phase])
    local layers = {}
    for layerIndex, layerSource in ipairs(scene.layers) do
      local role = careTradeRole(phase, layerIndex)
      local record
      if layerSource.link == true then
        local metadata = result(careTradeLayerLeafName(phase, layerIndex))
        record = {
          link = true,
          indices = assert(metadata.indicesPath, "trade link layer indices are missing: " .. role),
          width = metadata.width,
          height = metadata.height,
        }
      elseif layerSource.paletteOffsets ~= nil then
        local variants = {}
        for _, variant in ipairs(PokemonCareSources.tradeBackdropNames) do
          variants[variant] = screenRecord(
            careTradeLayerLeafName(phase, layerIndex, variant),
            string.format("%s/%s-%s.g4im", PokemonCareCache.tradeDir(), role, variant)
          )
        end
        record = { variants = variants }
      else
        record = screenRecord(
          careTradeLayerLeafName(phase, layerIndex),
          string.format("%s/%s.g4im", PokemonCareCache.tradeDir(), role)
        )
      end
      if layerSource.affine == true then
        record.affine = true
      end
      layers[layerIndex] = record
    end
    scenes[phase] = { layers = layers }
  end
  local effectSequences = {}
  for _, sequenceNo in ipairs(PokemonCareSources.tradeSprites.effect.sequences) do
    local group = frameGroup("pokemon-care.trade-sprites-effect-" .. tostring(sequenceNo), true)
    effectSequences[#effectSequences + 1] = { sequence = sequenceNo, frames = group.frames }
  end
  local streakSequences = {}
  for _, sequenceNo in ipairs(PokemonCareSources.tradeSprites.streak.sequences) do
    local leafName = "pokemon-care.trade-sprites-streak-" .. tostring(sequenceNo)
    local metadata = result(leafName)
    local group = frameGroup(leafName, true)
    local record = { sequence = sequenceNo, frames = group.frames }
    if metadata.playMode == "forward_loop" then
      record.loopStart = metadata.loopStartFrameIdx
    else
      assert(metadata.playMode == "forward", "trade streak sequence plays in reverse: " .. sequenceNo)
    end
    streakSequences[#streakSequences + 1] = record
  end
  local balloonDescriptor = careCopy(result("pokemon-care.trade-balloon").descriptor)
  assert(type(balloonDescriptor) == "table", "trade balloon descriptor is absent")
  for _, batch in ipairs(balloonDescriptor.batches or {}) do
    if type(batch.geometry) == "string" then
      batch.geometry = ModelAsset.retargetGeometry(batch.geometry, function(value)
        -- Native static banks already publish at the trade geometry paths;
        -- a bare content key would name the same content-addressed file.
        if value:sub(1, #PokemonCareCache.tradeDir()) == PokemonCareCache.tradeDir() then
          return value
        end
        return PokemonCareCache.tradeGeometryPath(value)
      end)
    end
  end
  for _, material in ipairs(balloonDescriptor.materials or {}) do
    -- The oracle scene-material shape carries the terrain texture-matrix
    -- fields only for terrain materials; the balloon is a building-style
    -- static model, so those projection fields do not enter the manifest.
    material.texWidth = nil
    material.texHeight = nil
    material.texMtxMode = nil
    material.srt = nil
    if material.texture ~= nil and type(material.texture) == "string" then
      material.texture = ModelAsset.retargetTexture(material.texture, function(value)
        if value:sub(1, #PokemonCareCache.tradeDir()) == PokemonCareCache.tradeDir() then
          return value
        end
        return PokemonCareCache.tradeTexturePath(value)
      end)
    end
  end
  local balloonValid, balloonErr = pcall(ModelAsset.validate, balloonDescriptor)
  assert(balloonValid, "trade balloon descriptor is invalid: " .. tostring(balloonErr))
  local tradeMessages = messageLines("pokemon-care.trade-messages")
  local tradeLines = PokemonCareSources.tradeSequenceLines
  local tradeWindow = PokemonCareSources.tradeArt.window
  local trade = {
    schema = PokemonCareAssetSchema.TRADE_SCHEMA,
    window = {
      x = tradeWindow.x * 8,
      y = tradeWindow.y * 8,
      width = tradeWindow.width * 8,
      height = tradeWindow.height * 8,
    },
    scenes = scenes,
    sprites = {
      effect = { sequences = effectSequences },
      streak = { sequences = streakSequences },
    },
    balloon = {
      model = balloonDescriptor,
      materialColors = (function()
        local material = assert(balloonDescriptor.materials[1], "trade balloon carries one material")
        local colors = assert(material.colors, "trade balloon material carries its color registers")
        local function rgb555(color)
          local function channel(value)
            return math.floor((value * 31 + 127) / 255)
          end
          return channel(color.r) + channel(color.g) * 32 + channel(color.b) * 1024
        end
        return {
          diffuseRgb555 = rgb555(colors.diffuse),
          ambientRgb555 = rgb555(colors.ambient),
          specularRgb555 = rgb555(colors.specular),
          emissionRgb555 = rgb555(colors.emission),
        }
      end)(),
    },
    pictures = {
      baseY = PokemonCareSources.tradePicture.baseY,
      sentTileX = PokemonCareSources.tradePicture.sentTileX,
      receivedTileX = PokemonCareSources.tradePicture.receivedTileX,
      heights = heights,
      animations = hatchAnimations,
    },
    messages = {
      send = lower(tradeMessages, tradeLines.send, careTradeMarker, false),
      farewell = lower(tradeMessages, tradeLines.farewell, careTradeMarker, false),
      received = lower(tradeMessages, tradeLines.received, careTradeMarker, false),
      takeCare = lower(tradeMessages, tradeLines.takeCare, careTradeMarker, false),
    },
  }
  local tradeValid, tradeErr = pcall(PokemonCareAssetSchema.assertTradeManifest, trade)
  assert(tradeValid, "care trade manifest violates its contract: " .. tostring(tradeErr))

  local reminderMessagesById = messageLines("pokemon-care.reminder-messages")
  local reminderSources = PokemonCareSources.relearnerMessages
  local reminderLines = {}
  local function addReminderLine(messageId)
    local line = lower(reminderMessagesById, messageId, careReminderMarker, true, true)
    if line ~= nil then
      reminderLines[#reminderLines + 1] = line
    end
  end
  for _, column in ipairs({ "tutor", "relearn" }) do
    local range = assert(reminderSources.columns[column])
    for messageId = range.first, range.last do
      addReminderLine(messageId)
    end
  end
  for _, messageId in pairs(reminderSources.labels) do
    addReminderLine(messageId)
  end
  table.sort(reminderLines, function(left, right)
    return left.id < right.id
  end)
  local windows = {}
  for _, template in ipairs(PokemonCareSources.relearnerArt.windows) do
    windows[template.key] = {
      x = template.x * 8,
      y = template.y * 8,
      width = template.width * 8,
      height = template.height * 8,
      framed = template.framed,
    }
  end
  local function arrowRecord(direction)
    local metadata = result("pokemon-care.reminder-arrow-" .. direction)
    local frame = assert(metadata.frames[1], "reminder arrow stages its frame")
    return { image = frame.path, width = frame.width, height = frame.height }
  end
  local reminder = {
    schema = PokemonCareAssetSchema.REMINDER_SCHEMA,
    main = screenRecord("pokemon-care.reminder-main", PokemonCareCache.reminderDir() .. "/reminder-main.g4im"),
    sub = screenRecord("pokemon-care.reminder-sub", PokemonCareCache.reminderDir() .. "/reminder-sub.g4im"),
    buttons = screenRecord("pokemon-care.reminder-buttons", PokemonCareCache.reminderDir() .. "/reminder-buttons.g4im"),
    scrollArrows = { up = arrowRecord("up"), down = arrowRecord("down") },
    windows = windows,
    messages = reminderLines,
  }
  local reminderValid, reminderErr = pcall(PokemonCareAssetSchema.assertReminderManifest, reminder)
  assert(reminderValid, "care reminder manifest violates its contract: " .. tostring(reminderErr))

  local catalog = result("pokemon-care.catalog").catalog
  assert(type(catalog) == "table", "care catalog projection is absent")
  local marker = PokemonCareCache.marker(
    romSha1,
    Hashing.hashLua({
      catalog = catalog,
      hatch = hatch,
      trade = trade,
      reminder = reminder,
    })
  )
  catalog = nil
  local references = {}
  local seenReference = {}
  local function addReferences(paths)
    for _, path in ipairs(paths) do
      if not seenReference[path] then
        seenReference[path] = true
        references[#references + 1] = path
      end
    end
  end
  addReferences(PokemonCareCache.referencedHatchPaths(hatch))
  addReferences(PokemonCareCache.tradeStagedPaths(trade))
  addReferences(PokemonCareCache.referencedReminderPaths(reminder))
  table.sort(references)
  return {
    records = {
      { role = "hatch", kind = "lua", value = careLiteral(hatch) },
      { role = "trade", kind = "lua", value = careLiteral(trade) },
      { role = "reminder", kind = "lua", value = careLiteral(reminder) },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

function Items.families(version)
  local function source(alias)
    return { kind = "rom_file", path = HgssArchives.resolve(alias, version.id).path }
  end
  local families = {
    {
      name = "items",
      operation = "hgss.items",
      sources = {
        itemData = source("item_data"),
        messages = source("messages"),
        itemIcons = source("item_icons"),
      },
      parameters = itemsParameters(version),
      outputs = {
        catalog = { kind = "file", path = ItemCache.catalogPath() },
        provenance = { kind = "file", path = ItemCache.provenancePath() },
        index = { kind = "file", path = ItemCache.indexPath() },
        iconManifest = { kind = "file", path = ItemCache.iconManifestPath() },
        icons = { kind = "file", path = ItemCache.iconImagePath() },
        marker = { kind = "file", path = ItemCache.markerPath() },
      },
      size = "normal",
    },
    {
      name = "pokemon-care.catalog",
      operation = "hgss.pokemon_care",
      sources = {
        eggSpecies = { kind = "rom_file", path = PokemonCareSources.eggSpeciesSource.path },
        eggMoves = { kind = "rom_file", path = PokemonCareSources.eggMoveSource.path },
        trades = { kind = "rom_file", path = PokemonCareSources.tradeTable.path },
        messages = source("messages"),
        tutorLearnsets = { kind = "rom_file", path = PokemonCareSources.tutorLearnsets.path },
      },
      parameters = careParameters(),
      outputs = {
        catalog = { kind = "file", path = PokemonCareCache.catalogPath() },
      },
      size = "normal",
    },
  }
  for _, family in ipairs(carePresentationFamilies(version)) do
    families[#families + 1] = family
  end
  return families
end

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

local function validateItems(cacheFs)
  return auditReady(cacheFs, "items", ItemCache.markerPath(), ItemCache.isReady)
end

local function validatePokemonCare(cacheFs)
  return auditReady(cacheFs, "pokemon-care", PokemonCareCache.markerPath(), PokemonCareCache.isReady)
end

Items.validators = {
  items = validateItems,
  ["pokemon-care"] = validatePokemonCare,
}

return Items
