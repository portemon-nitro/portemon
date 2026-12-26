-- Pokégear recipe: Lua-owned composition over generic operations. The

local HgssArchives = require("romdump.src.config.HgssArchives")
local PokegearCache = require("libs.assets.src.PokegearCache")
local PokegearSources = require("romdump.src.config.PokegearSources")
local PokegearPhoneScriptSources = require("romdump.src.config.PokegearPhoneScriptSources")
local PokegearRegionMap = require("romdump.src.build.recipes.support.PokegearRegionMap")

local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martScreenLayer = require("romdump.src.build.recipes.menus.Mart").martScreenLayer

-- Pokégear recipe: Lua-owned composition over generic operations. The
-- semantic catalog joins native phonebook records with the recipe's
-- family/bank/class tables, rematch rows validated against the trainer
-- archive count, phone-script definitions, and the version records;
-- screens, dim variants, palettes, sprite/cursor animation banks, the
-- fly list-menu tiles, source facts and resdat descriptor validation
-- are generic leaves. buildPokegearFinalize assembles the manifest,
-- provenance and marker emitted by the emit.bundle root.

local function pokegearMember(archiveKey, memberId)
  return martNarcMember(PokegearSources.archives[archiveKey].path, memberId)
end

local function pokegearPathMember(path, memberId)
  return martNarcMember(path, memberId)
end

local function pokegearDimParameter(banks)
  return {
    banks = banks,
    numerator = PokegearSources.dimPolicy.blendNumerator,
    divisor = PokegearSources.dimPolicy.blendDivisor,
  }
end

-- Screen leaves in render order; dim variants share their bright
-- counterpart's metrics size. The metrics leaves render the bright
-- screen layers grouped by archive to project every visual's size.
local function pokegearScreenSpecs()
  local specs = {}
  local function add(spec)
    specs[#specs + 1] = spec
  end
  local function triple(leaf, image, archiveKey, selection, dimBanks, metricsLeaf)
    add({
      leaf = leaf,
      image = image,
      archiveKey = archiveKey,
      selection = selection,
      dimBanks = dimBanks,
      metricsLeaf = metricsLeaf,
    })
  end
  for _, skin in ipairs(PokegearSources.skins) do
    local suffix = "-skin" .. skin
    local imageSuffix = "-skin-" .. skin
    local function bright(leaf, image, archiveKey, selection)
      triple(leaf, image, archiveKey, selection)
    end
    bright(
      "pokegear.screen-shell-foreground" .. suffix,
      "shell-foreground" .. imageSuffix,
      "shell",
      PokegearSources.shellForeground(skin)
    )
    bright(
      "pokegear.screen-shell-information" .. suffix,
      "shell-information" .. imageSuffix,
      "shell",
      PokegearSources.shellInformation(skin)
    )
    bright(
      "pokegear.screen-configure-foreground" .. suffix,
      "configure-foreground" .. imageSuffix,
      "configure",
      PokegearSources.configureForeground(skin)
    )
    bright(
      "pokegear.screen-configure-patch" .. suffix,
      "configure-patch" .. imageSuffix,
      "configure",
      PokegearSources.configurePatch(skin)
    )
    bright(
      "pokegear.screen-phone-foreground" .. suffix,
      "phone-foreground" .. imageSuffix,
      "phone",
      PokegearSources.phoneForeground(skin)
    )
    bright(
      "pokegear.screen-phone-upper" .. suffix,
      "phone-upper" .. imageSuffix,
      "phone",
      PokegearSources.phoneUpper(skin)
    )
    triple(
      "pokegear.screen-phone-foreground-dim" .. suffix,
      "phone-foreground-dim" .. imageSuffix,
      "phone",
      PokegearSources.phoneForeground(skin),
      PokegearSources.dimPolicy.foregroundDimBanks,
      "pokegear.screen-phone-foreground" .. suffix
    )
    triple(
      "pokegear.screen-phone-foreground-dim-choice" .. suffix,
      "phone-foreground-dim-choice" .. imageSuffix,
      "phone",
      PokegearSources.phoneForeground(skin),
      PokegearSources.dimPolicy.foregroundDimChoiceBanks,
      "pokegear.screen-phone-foreground" .. suffix
    )
    triple(
      "pokegear.screen-phone-dim-shell-foreground" .. suffix,
      "phone-dim-shell-foreground" .. imageSuffix,
      "shell",
      PokegearSources.shellForeground(skin),
      PokegearSources.dimPolicy.shellDimBanks,
      "pokegear.screen-shell-foreground" .. suffix
    )
    bright(
      "pokegear.screen-radio-main" .. suffix,
      "radio-main" .. imageSuffix,
      "radio",
      PokegearSources.radioMain(skin)
    )
    bright(
      "pokegear.screen-radio-second" .. suffix,
      "radio-second" .. imageSuffix,
      "radio",
      PokegearSources.radioSecond(skin)
    )
    bright(
      "pokegear.screen-radio-upper" .. suffix,
      "radio-upper" .. imageSuffix,
      "radio",
      PokegearSources.radioUpper(skin)
    )
    bright(
      "pokegear.screen-map-foreground" .. suffix,
      "map-foreground" .. imageSuffix,
      "map",
      PokegearSources.mapForeground(skin)
    )
    for _, plane in ipairs(PokegearSources.mapPlanes) do
      bright(
        "pokegear.screen-map-" .. plane.role .. suffix,
        plane.name .. imageSuffix,
        "map",
        PokegearSources[plane.selector](skin)
      )
    end
  end
  for _, role in ipairs(PokegearSources.flyRoleOrder) do
    triple("pokegear.screen-fly-" .. role, "fly-" .. role, "map", PokegearSources.fly[role])
  end
  return specs
end

-- Palette leaves: one bank projection per manifest palette role.
local function pokegearPaletteSpecs()
  local specs = {}
  local function add(leaf, path, memberId, bank)
    specs[#specs + 1] = { leaf = leaf, path = path, memberId = memberId, bank = bank }
  end
  local phonePath = PokegearSources.archives.phone.path
  local mapPath = PokegearSources.archives.map.path
  local radioPath = PokegearSources.archives.radio.path
  for _, skin in ipairs(PokegearSources.skins) do
    local suffix = "-skin" .. skin
    local phoneFg = PokegearSources.phoneForeground(skin)
    local phoneUpper = PokegearSources.phoneUpper(skin)
    add("pokegear.palette-phone-list" .. suffix, phonePath, phoneFg.palette, PokegearSources.phoneListPaletteBank)
    add("pokegear.palette-phone-tooltip" .. suffix, phonePath, phoneFg.palette, PokegearSources.phoneTooltipPaletteBank)
    add(
      "pokegear.palette-phone-window" .. suffix,
      phonePath,
      phoneUpper.palette,
      PokegearSources.phoneWindowPaletteBank
    )
    add(
      "pokegear.palette-radio-text-title" .. suffix,
      radioPath,
      PokegearSources.radioMain(skin).palette,
      PokegearSources.radioTitlePaletteBank
    )
    add(
      "pokegear.palette-radio-text-window" .. suffix,
      radioPath,
      PokegearSources.radioUpper(skin).palette,
      PokegearSources.radioWindowPaletteBank
    )
    local textMembers = PokegearSources.mapTextMembers(skin)
    add("pokegear.palette-map-text-upper" .. suffix, mapPath, textMembers.upper, PokegearSources.mapTextBanks.upper)
    add("pokegear.palette-map-text-lower" .. suffix, mapPath, textMembers.lower, PokegearSources.mapTextBanks.lower)
  end
  add(
    "pokegear.palette-fly-text-upper",
    mapPath,
    PokegearSources.flyTextMembers.upper,
    PokegearSources.mapTextBanks.upper
  )
  add(
    "pokegear.palette-fly-text-lower",
    mapPath,
    PokegearSources.flyTextMembers.lower,
    PokegearSources.mapTextBanks.lower
  )
  add("pokegear.palette-map-word", mapPath, PokegearSources.mapTextBanks.wordMember, PokegearSources.mapTextBanks.word)
  add("pokegear.palette-fly-menu", PokegearSources.listMenu.path, PokegearSources.listMenu.palette, 0)
  return specs
end

local function pokegearSequencePalettes(selection)
  local bySequence = {}
  for sequence, bank in pairs(selection.banks or {}) do
    bySequence[sequence] = { sequenceId = sequence - 1, paletteOverride = bank }
  end
  for sequence in pairs(selection.paletteMode1 or {}) do
    assert(bySequence[sequence] == nil, "pokegear sprite sequence palette selection is unambiguous")
    bySequence[sequence] = { sequenceId = sequence - 1 }
  end
  local sorted = {}
  for _, entry in pairs(bySequence) do
    sorted[#sorted + 1] = entry
  end
  table.sort(sorted, function(left, right)
    return left.sequenceId < right.sequenceId
  end)
  return sorted
end

local function pokegearFamilies(version)
  local trainerData = HgssArchives.resolve("trainer_data", version.id)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local assetDir = PokegearCache.assetDir()

  for _, spec in ipairs(pokegearScreenSpecs()) do
    local selection = spec.selection
    assert(selection.char ~= nil and selection.chars == nil, "pokegear screen selections name one character member")
    local parameters = { transparentZero = true, backdrop = false }
    if selection.layout ~= nil then
      parameters.layout = selection.layout
    end
    if spec.dimBanks ~= nil then
      parameters.paletteDim = pokegearDimParameter(spec.dimBanks)
    end
    add({
      name = spec.leaf,
      operation = "nitro.g2d.screen",
      sources = {
        character = pokegearMember(spec.archiveKey, selection.char),
        palette = pokegearMember(spec.archiveKey, selection.palette),
        screen = pokegearMember(spec.archiveKey, selection.screen),
      },
      parameters = parameters,
      outputs = { image = { kind = "file", path = assetDir .. "/" .. spec.image .. ".g4im" } },
      size = "normal",
    })
  end

  for _, archiveKey in ipairs({ "shell", "map", "configure", "phone", "radio" }) do
    local images = {}
    for _, spec in ipairs(pokegearScreenSpecs()) do
      if spec.archiveKey == archiveKey and spec.dimBanks == nil then
        local selection = spec.selection
        images[#images + 1] = martScreenLayer(
          pokegearMember(archiveKey, selection.char),
          pokegearMember(archiveKey, selection.palette),
          pokegearMember(archiveKey, selection.screen)
        )
      end
    end
    add({
      name = "pokegear.metrics-" .. archiveKey,
      operation = "raster.metrics",
      sources = {},
      parameters = { images = images },
      outputs = {},
      size = "normal",
    })
  end

  for _, spec in ipairs(pokegearPaletteSpecs()) do
    add({
      name = spec.leaf,
      operation = "nitro.g2d.palette",
      sources = { palette = pokegearPathMember(spec.path, spec.memberId) },
      parameters = { banks = { spec.bank } },
      outputs = {},
      size = "normal",
    })
  end

  add({
    name = "pokegear.tiles-fly-menu",
    operation = "nitro.g2d.tiles",
    sources = {
      character = pokegearPathMember(PokegearSources.listMenu.path, PokegearSources.listMenu.char),
      palette = pokegearPathMember(PokegearSources.listMenu.path, PokegearSources.listMenu.palette),
    },
    parameters = { allTiles = true, paletteBank = 0 },
    outputs = { image = { kind = "file", path = assetDir .. "/fly-menu-tiles.g4im" } },
    size = "normal",
  })

  local function animationBankFamily(
    name,
    archiveKey,
    character,
    paletteMember,
    cell,
    anim,
    prefix,
    selection,
    dimBanks
  )
    local parameters = { allSequences = true }
    if selection ~= nil then
      parameters.defaultPaletteOverride = 0
      local palettes = pokegearSequencePalettes(selection)
      if #palettes > 0 then
        parameters.sequencePalettes = palettes
      end
    end
    if dimBanks ~= nil then
      parameters.paletteDim = pokegearDimParameter(dimBanks)
    end
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = pokegearMember(archiveKey, character),
        palette = pokegearMember(archiveKey, paletteMember),
        cells = pokegearMember(archiveKey, cell),
        animation = pokegearMember(archiveKey, anim),
      },
      parameters = parameters,
      outputs = {
        frames = {
          kind = "id",
          directory = assetDir .. "/" .. prefix .. "-",
          suffix = ".g4im",
          minDigits = 0,
          idBase = 1,
          sequenceSeparator = "-",
          sequenceIdBase = 1,
          sequenceMinDigits = 0,
        },
      },
      size = "normal",
    })
  end

  for _, setName in ipairs(PokegearSources.mapSpriteOrder) do
    local selection = PokegearSources.mapSprites[setName]
    animationBankFamily(
      "pokegear.animation-map-sprite-" .. setName,
      "map",
      selection.char,
      PokegearSources.mapSpritePalette,
      selection.cell,
      selection.anim,
      "map-sprite-" .. setName,
      selection
    )
  end
  for _, setName in ipairs(PokegearSources.configureSpriteOrder) do
    local selection = PokegearSources.configureSprites[setName]
    animationBankFamily(
      "pokegear.animation-configure-sprite-" .. setName,
      "configure",
      selection.char,
      PokegearSources.configureSpritePalette,
      selection.cell,
      selection.anim,
      "configure-sprite-" .. setName,
      selection
    )
  end
  for _, setName in ipairs(PokegearSources.phoneSpriteOrder) do
    local selection = PokegearSources.phoneSprites[setName]
    animationBankFamily(
      "pokegear.animation-phone-sprite-" .. setName,
      "phone",
      selection.char,
      PokegearSources.phoneSpritePalette,
      selection.cell,
      selection.anim,
      "phone-sprite-" .. setName,
      selection
    )
    animationBankFamily(
      "pokegear.animation-phone-sprite-dim-" .. setName,
      "phone",
      selection.char,
      PokegearSources.phoneSpritePalette,
      selection.cell,
      selection.anim,
      "phone-sprite-dim-" .. setName,
      selection,
      PokegearSources.dimPolicy.spriteDimBanks
    )
  end

  for _, setName in ipairs(PokegearSources.radioSpriteOrder) do
    local selection = PokegearSources.radioSprites[setName]
    animationBankFamily(
      "pokegear.animation-radio-sprite-" .. setName,
      "radio",
      selection.char,
      PokegearSources.radioSpritePalette,
      selection.cell,
      selection.anim,
      "radio-sprite-" .. setName,
      selection
    )
  end

  local cursor = PokegearSources.shellCursor
  animationBankFamily(
    "pokegear.animation-shell-cursor-flat",
    "shell",
    cursor.characterBase,
    cursor.paletteBase,
    cursor.cell,
    cursor.anim,
    "shell-cursor"
  )
  for _, skin in ipairs(PokegearSources.skins) do
    animationBankFamily(
      "pokegear.animation-shell-cursor-skin" .. skin,
      "shell",
      cursor.characterBase + skin,
      cursor.paletteBase + skin,
      cursor.cell,
      cursor.anim,
      "shell-cursor-skin-" .. skin
    )
  end

  for _, archiveKey in ipairs({ "shell", "map", "configure", "phone", "radio" }) do
    local spec = PokegearSources.archives[archiveKey]
    local facts = { { role = "archive", source = { kind = "rom_file", path = spec.path } } }
    for memberId = spec.firstMember, spec.lastMember do
      facts[#facts + 1] = { role = "member-" .. memberId, source = pokegearMember(archiveKey, memberId) }
    end
    add({
      name = "pokegear.source-facts-" .. archiveKey,
      operation = "hgss.source_facts",
      sources = {},
      parameters = { facts = facts },
      outputs = {},
      size = "normal",
    })
  end

  do
    local facts = {
      {
        role = "sprite-archive",
        source = { kind = "rom_file", path = PokegearSources.spriteArchive.path },
      },
    }
    for _, setName in ipairs(PokegearSources.spriteBindingOrder) do
      local binding = PokegearSources.spriteBindings[setName]
      for _, memberId in ipairs({ binding.char, binding.palette, binding.cell, binding.anim, binding.header }) do
        facts[#facts + 1] = {
          role = "member-" .. memberId,
          source = pokegearPathMember(PokegearSources.spriteArchive.path, memberId),
        }
      end
    end
    add({
      name = "pokegear.source-facts-sprites",
      operation = "hgss.source_facts",
      sources = {},
      parameters = { facts = facts },
      outputs = {},
      size = "normal",
    })
  end

  add({
    name = "pokegear.source-facts-phonebook",
    operation = "hgss.source_facts",
    sources = {},
    parameters = {
      facts = {
        { role = "phonebook", source = { kind = "rom_file", path = PokegearSources.phonebook.path } },
        { role = "trainer-data", source = { kind = "rom_file", path = trainerData.path } },
      },
    },
    outputs = {},
    size = "normal",
  })

  add({
    name = "pokegear.phonebook",
    operation = "hgss.phonebook",
    sources = { source = { kind = "rom_file", path = PokegearSources.phonebook.path } },
    parameters = { recordBytes = PokegearSources.phonebook.recordBytes },
    outputs = {},
    size = "normal",
  })

  local transferModes = {}
  for mode in pairs(PokegearSources.supportedTransferModes) do
    transferModes[#transferModes + 1] = mode
  end
  table.sort(transferModes)
  for _, setName in ipairs(PokegearSources.spriteBindingOrder) do
    local binding = PokegearSources.spriteBindings[setName]
    add({
      name = "pokegear.resdat-" .. setName,
      operation = "nitro.g2d.resdat_validate",
      sources = {
        lists = {
          pokegearPathMember(PokegearSources.spriteArchive.path, binding.char),
          pokegearPathMember(PokegearSources.spriteArchive.path, binding.palette),
          pokegearPathMember(PokegearSources.spriteArchive.path, binding.cell),
          pokegearPathMember(PokegearSources.spriteArchive.path, binding.anim),
        },
        header = pokegearPathMember(PokegearSources.spriteArchive.path, binding.header),
      },
      parameters = {
        listWords = PokegearSources.resdatListWords,
        headerWords = PokegearSources.resdatHeaderWords,
        sentinelU32 = PokegearSources.resdatSentinelU32,
        supportedTransferModes = transferModes,
      },
      outputs = {},
      size = "normal",
    })
  end

  add({
    name = "pokegear",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = PokegearCache.manifestPath() },
      provenance = { kind = "file", path = PokegearCache.provenancePath() },
      marker = { kind = "file", path = PokegearCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- Builds the pokegear emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed
-- metadata; `romSha1` is the verified source identity from the frozen
-- profile and `versionId` the recipe version.
local function buildPokegearFinalize(results, romSha1, versionId)
  local Hashing = require("romdump.src.build.Hashing")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local function resultOf(name)
    return assert(results[name], "pokegear finalize needs adopted results for " .. name)
  end
  local function factsOf(name)
    local byRole = {}
    for _, fact in ipairs(resultOf(name).facts) do
      byRole[fact.role] = fact
    end
    return byRole
  end
  local assetDir = PokegearCache.assetDir()
  local function visualOf(image, width, height)
    return { image = assetDir .. "/" .. image .. ".g4im", width = width, height = height, anchorX = 0, anchorY = 0 }
  end

  local screenSizes = {}
  for _, archiveKey in ipairs({ "shell", "map", "configure", "phone", "radio" }) do
    local sizes = resultOf("pokegear.metrics-" .. archiveKey).imageSizes
    local index = 0
    for _, spec in ipairs(pokegearScreenSpecs()) do
      if spec.archiveKey == archiveKey and spec.dimBanks == nil then
        index = index + 1
        local size = assert(sizes[index], "pokegear metrics covers screen " .. spec.leaf)
        screenSizes[spec.leaf] = size
      end
    end
    assert(index == #sizes, "pokegear metrics leaf covers exactly its screens: " .. archiveKey)
  end
  local function screenVisual(spec)
    local size = assert(screenSizes[spec.metricsLeaf or spec.leaf], "pokegear screen size for " .. spec.leaf)
    return visualOf(spec.image, size.width, size.height)
  end
  local screensByLeaf = {}
  for _, spec in ipairs(pokegearScreenSpecs()) do
    screensByLeaf[spec.leaf] = screenVisual(spec)
  end
  local function skinScreen(role, skin)
    return screensByLeaf["pokegear.screen-" .. role .. "-skin" .. skin]
  end

  local function paletteColors(leaf)
    local entries = resultOf(leaf).entries
    assert(#entries == 16, "pokegear palette leaf carries one bank: " .. leaf)
    local colors = {}
    for _, entry in ipairs(entries) do
      colors[entry.index % 16 + 1] = { r = entry.r, g = entry.g, b = entry.b }
    end
    assert(#colors == 16, "pokegear palette leaf covers its bank: " .. leaf)
    return colors
  end
  local palettesByLeaf = {}
  for _, spec in ipairs(pokegearPaletteSpecs()) do
    palettesByLeaf[spec.leaf] = paletteColors(spec.leaf)
  end

  local function dimChannel(expanded)
    local source = nil
    for channel = 0, 31 do
      if math.floor((channel * 255 + 15) / 31) == expanded then
        source = channel
        break
      end
    end
    assert(source ~= nil, "pokegear dim blend needs a source 5-bit channel")
    local policy = PokegearSources.dimPolicy
    local blended = source + math.floor(((0 - source) * policy.blendNumerator) / policy.blendDivisor)
    return math.floor((blended * 255 + 15) / 31)
  end
  local function dimmedColors(colors)
    local out = {}
    for index, color in ipairs(colors) do
      out[index] = { r = dimChannel(color.r), g = dimChannel(color.g), b = dimChannel(color.b) }
    end
    return out
  end

  local function animationFrames(sequences)
    local bySequence = {}
    for _, sequence in ipairs(sequences) do
      local frames = {}
      for index, frame in ipairs(sequence.frames) do
        frames[index] = {
          image = frame.path,
          width = frame.width,
          height = frame.height,
          anchorX = frame.originX,
          anchorY = frame.originY,
          duration = frame.duration,
        }
      end
      bySequence[sequence.sequenceId + 1] = {
        frames = frames,
        playMode = sequence.playMode,
        loopStartFrameIdx = sequence.loopStartFrameIdx,
      }
    end
    return bySequence
  end

  local entries = {}
  for _, archiveKey in ipairs({ "shell", "map", "configure", "phone", "radio" }) do
    local spec = PokegearSources.archives[archiveKey]
    local facts = factsOf("pokegear.source-facts-" .. archiveKey)
    assert(
      facts.archive ~= nil and facts.archive.memberCount == spec.memberCount,
      "pokegear source archive has an unexpected member count: " .. spec.path
    )
    for memberId = spec.firstMember, spec.lastMember do
      local fact = assert(facts["member-" .. memberId], "pokegear archive fact for member " .. memberId)
      entries[#entries + 1] = { path = spec.path, member = memberId, sha1 = fact.sha1 }
    end
  end

  local catalogFacts = factsOf("pokegear.source-facts-phonebook")
  local trainerCount =
    assert(catalogFacts["trainer-data"].memberCount, "pokegear trainer archive fact carries its count")
  local phonebookSha1 = assert(catalogFacts.phonebook.sha1, "pokegear phonebook fact carries its hash")

  local labels = PokegearSources.phoneClassLabels
  local function classReference(trainerClass)
    if trainerClass == labels.motherClass then
      return { kind = "blank" }
    end
    if trainerClass >= labels.professorClass then
      return {
        kind = "message",
        bank = labels.specialBank,
        entry = trainerClass - labels.professorClass + labels.specialFirstEntry,
      }
    end
    return { kind = "message", bank = labels.trainerBank, entry = trainerClass }
  end
  local function genericHeaders(id)
    local source = PokegearSources.phoneGenericHeaders[id]
    if source == nil then
      return nil
    end
    local out = {}
    for _, half in ipairs({ "outgoing", "incoming" }) do
      local rows = source[half]
      assert(type(rows) == "table" and #rows == 8, "generic header tables carry eight rows per direction")
      local copied = {}
      for index, row in ipairs(rows) do
        assert(type(row) == "table" and #row == 4, "generic header rows carry four fields")
        copied[index] = { row[1], row[2], row[3], row[4] }
      end
      out[half] = copied
    end
    return out
  end

  local PokegearMapCatalog = require("romdump.src.build.recipes.support.MapCatalog")
  local contacts, contactOrder, seenContacts = {}, {}, {}
  for sourceIndex, record in ipairs(resultOf("pokegear.phonebook").records) do
    local index = sourceIndex - 1
    local family = PokegearSources.phoneContactFamilies[record.id + 1]
    assert(type(family) == "string" and family ~= "", "phonebook contact id names no conversation family")
    local messageBank = PokegearSources.phoneMessageBanks[record.id + 1]
    assert(type(messageBank) == "number", "phonebook contact id names no message bank")
    local key = string.format("hg.trainer.%d.map.%d.contact.%d", record.trainerClass, record.trainerId, record.id)
    assert(not seenContacts[key], "duplicate pokegear contact identity " .. key)
    seenContacts[key] = true
    contacts[#contacts + 1] = {
      key = key,
      sourceIndex = index,
      id = record.id,
      family = family,
      entryType = record.entryType,
      trainerClass = record.trainerClass,
      trainerId = record.trainerId,
      mapId = record.mapId,
      mapSectionNativeId = PokegearMapCatalog.require(record.mapId).mapSectionNativeId,
      wildEncounterMemberId = PokegearMapCatalog.require(record.mapId).wildEncounterMemberId,
      gift = record.gift,
      phoneScriptIfLocal = record.phoneScriptIfLocal,
      greetingMsgSet = record.greetingMsgSet,
      messageBank = messageBank,
      name = { bank = messageBank, entry = 0 },
      class = classReference(record.trainerClass),
      rematchWeekday = record.rematchWeekday,
      rematchTimeOfDay = record.rematchTimeOfDay,
      randomCallGroup = record.randomCallGroup,
      sortWeights = record.sortWeights,
      sortWeight = record.sortWeights[1],
      genericHeaders = genericHeaders(record.id),
    }
    contactOrder[#contactOrder + 1] = key
  end

  local definitions = {}
  local scriptDefinitions = PokegearPhoneScriptSources.definitions
  assert(
    type(scriptDefinitions) == "table" and #scriptDefinitions == PokegearPhoneScriptSources.scriptCount,
    "pokegear phone script table is complete"
  )
  for index, source in ipairs(scriptDefinitions) do
    assert(source.id == index, "pokegear phone script IDs are contiguous")
    for _, gender in ipairs({ "male", "female" }) do
      local ref = source[gender]
      assert(
        type(ref) == "table" and ref.bank >= 641 and ref.bank <= 716 and ref.entry >= 0,
        "phone script message references a phone bank entry"
      )
    end
    assert(source.male.bank == source.female.bank, "gendered phone lines stay in one caller bank")
    assert(
      source.kind == "none"
        or source.kind == "flag"
        or source.kind == "rematch"
        or source.kind == "item"
        or source.kind == "word",
      "pokegear phone script kinds use the source enum"
    )
    definitions[index] = {
      id = source.id,
      male = { bank = source.male.bank, entry = source.male.entry },
      female = { bank = source.female.bank, entry = source.female.entry },
      kind = source.kind,
      param0 = source.param0,
      param1 = source.param1,
    }
  end

  local rematches = {}
  for _, row in ipairs(PokegearSources.trainerRematchSets) do
    assert(type(row) == "table" and #row == 6, "pokegear rematch row carries six entries")
    local base = row[1]
    assert(type(base) == "number" and base % 1 == 0 and base >= 1, "pokegear rematch row names its base trainer")
    assert(rematches[base] == nil, "pokegear rematch row repeats its base trainer")
    local rowEntries = {}
    for position = 1, 6 do
      local trainer = row[position]
      local sentinel = trainer == 0 or trainer == 0xFFFF
      assert(
        type(trainer) == "number"
          and trainer % 1 == 0
          and trainer >= 0
          and trainer <= 0xFFFF
          and (sentinel or trainer < trainerCount),
        "pokegear rematch row references a missing trainer"
      )
      rowEntries[position] = trainer
    end
    rematches[base] = rowEntries
  end
  assert(next(rematches) ~= nil, "pokegear rematch table is not empty")

  local radioAudio, radioAudioErr = PokegearSources.radioAudioRecords(versionId)
  assert(
    radioAudio ~= nil,
    "the Pokegear catalog requires the supplied radio audio role binding for "
      .. versionId
      .. (radioAudioErr ~= nil and (": " .. tostring(radioAudioErr.message or radioAudioErr)) or "")
  )
  local outbreakMaps = (function()
    local specialOnly = {
      ["MAP_NATIONAL_PARK_BUG_CATCHING_CONTEST"] = true,
      ["MAP_SAFARI_ZONE_ENTRANCE_EXTERIOR"] = true,
      ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT"] = true,
      ["MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT"] = true,
      ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT_2"] = true,
      ["MAP_MOUNT_MOON_SQUARE_CLEFAIRY_EVENT"] = true,
    }
    local MapReference = require("romdump.src.build.recipes.support.MapCatalog")
    local maps = {}
    for record in MapReference.all() do
      local memberId =
        assert(record.wildEncounterMemberId, "map header " .. tostring(record.id) .. " names its encounter member")
      local special = record.mapType == "INVALID" or specialOnly[record.symbol] == true
      if memberId >= 0 and memberId < 255 and not special then
        maps[#maps + 1] = {
          mapId = record.id,
          mapSymbol = record.symbol,
          memberId = memberId,
          sectionEntry = assert(
            record.mapSectionNativeId,
            "map header " .. tostring(record.id) .. " names its section"
          ),
        }
      end
    end
    table.sort(maps, function(left, right)
      return left.mapId < right.mapId
    end)
    return maps
  end)()
  -- Talk candidate maps: every header with a wild encounter member
  -- outside the filter list, in map-id order. Routes 47/48 keep
  -- their entries; the runtime gates them on their flypoint fact
  -- like the source.
  local talkMaps = (function()
    local talkFiltered = {
      ["MAP_MOUNT_MOON_SQUARE"] = true,
      ["MAP_MOUNT_MOON_SQUARE_CLEFAIRY_EVENT"] = true,
      ["MAP_NATIONAL_PARK_BUG_CATCHING_CONTEST"] = true,
      ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL"] = true,
      ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT"] = true,
      ["MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT"] = true,
      ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT_2"] = true,
      ["MAP_ICE_PATH_B1F"] = true,
      ["MAP_ICE_PATH_B2F"] = true,
      ["MAP_ICE_PATH_B3F"] = true,
      ["MAP_WHIRL_ISLANDS_B1F"] = true,
      ["MAP_WHIRL_ISLANDS_B2F"] = true,
      ["MAP_TOHJO_FALLS_HIDDEN_ROOM"] = true,
      ["MAP_SAFARI_ZONE_ENTRANCE_EXTERIOR"] = true,
    }
    local MapReference = require("romdump.src.build.recipes.support.MapCatalog")
    local maps = {}
    for record in MapReference.all() do
      local memberId =
        assert(record.wildEncounterMemberId, "map header " .. tostring(record.id) .. " names its encounter member")
      if memberId >= 0 and memberId < 255 and talkFiltered[record.symbol] ~= true then
        maps[#maps + 1] = {
          mapId = record.id,
          mapSymbol = record.symbol,
          region = assert(record.region, "map header " .. tostring(record.id) .. " names its region"),
          sectionEntry = assert(
            record.mapSectionNativeId,
            "map header " .. tostring(record.id) .. " names its section"
          ),
          memberId = memberId,
        }
      end
    end
    return maps
  end)()
  local outbreakOrder = (function()
    local bySymbol = {}
    for _, binding in ipairs(outbreakMaps) do
      assert(bySymbol[binding.mapSymbol] == nil, "the frozen map reference repeats symbol " .. binding.mapSymbol)
      bySymbol[binding.mapSymbol] = binding
    end
    local methods = { land = true, surf = true, fish = true }
    local compiled = {}
    local seenMapIds = {}
    for index, entry in ipairs(PokegearSources.outbreakOrder) do
      assert(type(entry) == "table", "supplied outbreak order " .. index .. " must be a record")
      for key in pairs(entry) do
        assert(
          key == "mapSymbol" or key == "method",
          "supplied outbreak order " .. index .. " has unexpected key " .. tostring(key)
        )
      end
      assert(
        type(entry.mapSymbol) == "string" and entry.mapSymbol ~= "",
        "supplied outbreak order " .. index .. " must name its map symbol"
      )
      assert(methods[entry.method] == true, "supplied outbreak order " .. index .. " must name a source method")
      local binding = bySymbol[entry.mapSymbol]
      assert(
        binding ~= nil,
        "supplied outbreak order " .. index .. " references no ordinary field encounter map: " .. entry.mapSymbol
      )
      assert(not seenMapIds[binding.mapId], "supplied outbreak order " .. index .. " repeats map id " .. binding.mapId)
      seenMapIds[binding.mapId] = true
      compiled[#compiled + 1] = { mapId = binding.mapId, method = entry.method }
    end
    assert(#compiled > 0, "the supplied outbreak order is empty")
    return compiled
  end)()

  local catalog = {
    contacts = contacts,
    contactOrder = contactOrder,
    callDefinitions = definitions,
    callTriggers = PokegearSources.phoneTriggerRecords(versionId),
    rematches = rematches,
    gifts = {},
    momPurchases = PokegearSources.momPurchaseRecords(versionId),
    locations = PokegearSources.mapLocationRecords(versionId),
    flypoints = PokegearSources.mapFlypointRecords(versionId),
    regionMap = PokegearRegionMap.regionMapRecords(),
    reception = PokegearSources.radioReceptionRecords(versionId),
    shows = PokegearSources.broadcastShowRecords(versionId),
    radioEffects = {},
    outbreakMaps = outbreakMaps,
    outbreakOrder = outbreakOrder,
    talkMaps = talkMaps,
    radioAudio = radioAudio,
    landmarkLabels = {
      bank = labels.landmarkBank,
      fallbackBank = labels.landmarkFallbackBank,
      fallbackEntry = labels.landmarkFallbackEntry,
    },
  }
  local sourceHash = Hashing.hashLua({
    catalog = catalog,
    classLabels = PokegearSources.phoneClassLabels,
    rematchTrainerCount = trainerCount,
  })
  entries[#entries + 1] = { name = PokegearSources.phonebook.path, sha1 = phonebookSha1 }
  entries[#entries + 1] = { name = "pokegear-phone-catalog", sha1 = sourceHash }

  local spriteFacts = factsOf("pokegear.source-facts-sprites")
  assert(
    spriteFacts["sprite-archive"] ~= nil
      and spriteFacts["sprite-archive"].memberCount == PokegearSources.spriteArchive.memberCount,
    "pokegear sprite archive has an unexpected member count"
  )
  for _, setName in ipairs(PokegearSources.spriteBindingOrder) do
    local binding = PokegearSources.spriteBindings[setName]
    local validated = resultOf("pokegear.resdat-" .. setName)
    assert(#validated.listRecordCounts == 4, "pokegear resdat leaf validates four lists")
    for _, memberId in ipairs({ binding.char, binding.palette, binding.cell, binding.anim, binding.header }) do
      local fact = assert(spriteFacts["member-" .. memberId], "pokegear sprite archive fact for member " .. memberId)
      entries[#entries + 1] = { path = PokegearSources.spriteArchive.path, member = memberId, sha1 = fact.sha1 }
    end
  end

  local function keyedVisuals(role)
    local out = {}
    for _, skin in ipairs(PokegearSources.skins) do
      out[skin] = skinScreen(role, skin)
    end
    return out
  end
  local function spriteSets(prefix, order)
    local out = {}
    for _, setName in ipairs(order) do
      out[setName] = animationFrames(resultOf("pokegear.animation-" .. prefix .. "-" .. setName).sequences)
    end
    return out
  end

  local radioTextPalette = {}
  for _, skin in ipairs(PokegearSources.skins) do
    local suffix = "-skin" .. skin
    radioTextPalette[skin] = {
      title = palettesByLeaf["pokegear.palette-radio-text-title" .. suffix],
      window = palettesByLeaf["pokegear.palette-radio-text-window" .. suffix],
    }
  end

  local shellForeground = keyedVisuals("shell-foreground")
  local skins = {}
  for _, skin in ipairs(PokegearSources.skins) do
    skins[skin] = shellForeground[skin]
  end

  local mapForeground = keyedVisuals("map-foreground")
  local mapFields = { foreground = mapForeground }
  for _, plane in ipairs(PokegearSources.mapPlanes) do
    mapFields[plane.role] = keyedVisuals("map-" .. plane.role)
  end
  mapFields.sprites = spriteSets("map-sprite", PokegearSources.mapSpriteOrder)
  local mapTextPalette = {}
  for _, skin in ipairs(PokegearSources.skins) do
    local suffix = "-skin" .. skin
    mapTextPalette[skin] = {
      upper = palettesByLeaf["pokegear.palette-map-text-upper" .. suffix],
      lower = palettesByLeaf["pokegear.palette-map-text-lower" .. suffix],
    }
  end
  mapFields.textPalette = mapTextPalette
  mapFields.wordPalette = palettesByLeaf["pokegear.palette-map-word"]

  local phoneListPalette = {}
  local phoneListPaletteDim = {}
  local phoneTooltipPalette = {}
  local phoneWindowPalette = {}
  for _, skin in ipairs(PokegearSources.skins) do
    local suffix = "-skin" .. skin
    local listPalette = palettesByLeaf["pokegear.palette-phone-list" .. suffix]
    phoneListPalette[skin] = listPalette
    phoneListPaletteDim[skin] = dimmedColors(listPalette)
    phoneTooltipPalette[skin] = palettesByLeaf["pokegear.palette-phone-tooltip" .. suffix]
    phoneWindowPalette[skin] = palettesByLeaf["pokegear.palette-phone-window" .. suffix]
  end

  local flyTilesResult = resultOf("pokegear.tiles-fly-menu")
  local fly = {
    textPalette = {
      upper = palettesByLeaf["pokegear.palette-fly-text-upper"],
      lower = palettesByLeaf["pokegear.palette-fly-text-lower"],
    },
    menuTiles = visualOf("fly-menu-tiles", flyTilesResult.width, flyTilesResult.height),
    menuPalette = palettesByLeaf["pokegear.palette-fly-menu"],
  }
  assert(flyTilesResult.path == assetDir .. "/fly-menu-tiles.g4im", "pokegear fly menu tiles path matches its binding")
  for _, role in ipairs(PokegearSources.flyRoleOrder) do
    fly[role] = screensByLeaf["pokegear.screen-fly-" .. role]
  end

  local sequences = {}
  for sequenceId, sequence in pairs(animationFrames(resultOf("pokegear.animation-shell-cursor-flat").sequences)) do
    sequences["shell.cursor." .. sequenceId] = sequence
  end
  local cursorSkins = {}
  for _, skin in ipairs(PokegearSources.skins) do
    local byId = animationFrames(resultOf("pokegear.animation-shell-cursor-skin" .. skin).sequences)
    local map = {}
    for sequenceId, sequence in pairs(byId) do
      map["shell.cursor." .. sequenceId] = sequence
    end
    cursorSkins[skin] = map
  end
  sequences["shell.cursor.skins"] = cursorSkins

  local manifest = {
    schema = PokegearAssetSchema.SCHEMA,
    skins = skins,
    shell = {
      foreground = shellForeground,
      information = keyedVisuals("shell-information"),
    },
    configure = {
      foreground = keyedVisuals("configure-foreground"),
      patch = keyedVisuals("configure-patch"),
      sprites = spriteSets("configure-sprite", PokegearSources.configureSpriteOrder),
    },
    phone = {
      foreground = keyedVisuals("phone-foreground"),
      foregroundDim = keyedVisuals("phone-foreground-dim"),
      foregroundDimChoice = keyedVisuals("phone-foreground-dim-choice"),
      dimShellForeground = keyedVisuals("phone-dim-shell-foreground"),
      upper = keyedVisuals("phone-upper"),
      listPalette = phoneListPalette,
      listPaletteDim = phoneListPaletteDim,
      tooltipPalette = phoneTooltipPalette,
      windowPalette = phoneWindowPalette,
      sprites = spriteSets("phone-sprite", PokegearSources.phoneSpriteOrder),
      spritesDim = spriteSets("phone-sprite-dim", PokegearSources.phoneSpriteOrder),
    },
    map = mapFields,
    fly = fly,
    radio = {
      main = keyedVisuals("radio-main"),
      second = keyedVisuals("radio-second"),
      upper = keyedVisuals("radio-upper"),
      sprites = spriteSets("radio-sprite", PokegearSources.radioSpriteOrder),
      textPalette = radioTextPalette,
    },
    catalog = catalog,
    text = {},
    sequences = sequences,
  }
  local ok, schemaErr = pcall(PokegearAssetSchema.assertManifest, manifest)
  assert(ok, "compiled pokegear manifest is invalid: " .. tostring(schemaErr))

  local selections = {}
  local function tripleSelection(role, archiveKey, selection)
    selections[role] = { path = PokegearSources.archives[archiveKey].path, members = selection }
  end
  for _, skin in ipairs(PokegearSources.skins) do
    local suffix = "skin" .. skin
    tripleSelection("shell.foreground." .. suffix, "shell", PokegearSources.shellForeground(skin))
    tripleSelection("shell.information." .. suffix, "shell", PokegearSources.shellInformation(skin))
    tripleSelection("configure.foreground." .. suffix, "configure", PokegearSources.configureForeground(skin))
    tripleSelection("configure.patch." .. suffix, "configure", PokegearSources.configurePatch(skin))
    tripleSelection("phone.foreground." .. suffix, "phone", PokegearSources.phoneForeground(skin))
    tripleSelection("phone.upper." .. suffix, "phone", PokegearSources.phoneUpper(skin))
    tripleSelection("radio.main." .. suffix, "radio", PokegearSources.radioMain(skin))
    tripleSelection("radio.second." .. suffix, "radio", PokegearSources.radioSecond(skin))
    tripleSelection("radio.upper." .. suffix, "radio", PokegearSources.radioUpper(skin))
    tripleSelection("map.foreground." .. suffix, "map", PokegearSources.mapForeground(skin))
    for _, plane in ipairs(PokegearSources.mapPlanes) do
      tripleSelection("map." .. plane.role .. "." .. suffix, "map", PokegearSources[plane.selector](skin))
    end
  end
  selections["fly.menu"] = {
    path = PokegearSources.listMenu.path,
    members = { char = PokegearSources.listMenu.char, palette = PokegearSources.listMenu.palette },
  }
  for _, role in ipairs(PokegearSources.flyRoleOrder) do
    tripleSelection("fly." .. role, "map", PokegearSources.fly[role])
  end
  local function spriteSelection(role, archiveKey, selection, paletteMember)
    selections[role] = {
      path = PokegearSources.archives[archiveKey].path,
      members = {
        char = selection.char,
        cell = selection.cell,
        anim = selection.anim,
        palette = paletteMember,
        banks = selection.banks,
      },
    }
  end
  for _, setName in ipairs(PokegearSources.mapSpriteOrder) do
    spriteSelection(
      "map.sprites." .. setName,
      "map",
      PokegearSources.mapSprites[setName],
      PokegearSources.mapSpritePalette
    )
  end
  for _, setName in ipairs(PokegearSources.configureSpriteOrder) do
    spriteSelection(
      "configure.sprites." .. setName,
      "configure",
      PokegearSources.configureSprites[setName],
      PokegearSources.configureSpritePalette
    )
  end
  for _, setName in ipairs(PokegearSources.phoneSpriteOrder) do
    spriteSelection(
      "phone.sprites." .. setName,
      "phone",
      PokegearSources.phoneSprites[setName],
      PokegearSources.phoneSpritePalette
    )
  end
  for _, setName in ipairs(PokegearSources.radioSpriteOrder) do
    spriteSelection(
      "radio.sprites." .. setName,
      "radio",
      PokegearSources.radioSprites[setName],
      PokegearSources.radioSpritePalette
    )
  end

  local provenance = {
    schema = PokegearCache.SCHEMA,
    cacheFormat = PokegearCache.FORMAT,
    versionId = versionId,
    versionRomSha1 = romSha1,
    source = PokegearSources.provenance,
    selections = selections,
    entries = entries,
    dependencies = { PokegearCache.FORMAT .. ":" .. PokegearCache.SCHEMA },
  }
  local dependencyHash = Hashing.hashLua(provenance)
  provenance.dependencyHash = dependencyHash
  local marker = PokegearCache.marker(romSha1, dependencyHash)
  local references = PokegearCache.referencedPaths(manifest)
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = manifest },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = provenance },
    },
    references = references,
  }
end

return {
  families = pokegearFamilies,
  buildPokegearFinalize = buildPokegearFinalize,
}
