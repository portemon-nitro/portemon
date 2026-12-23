-- Mon-family source bindings for the production plan.

local BattleSources = require("romdump.src.config.BattleSources")
local FieldMessages = require("romdump.src.config.FieldMessages")
local charmap = require("romdump.src.catalog.hgss.charmap")
local HgssArchives = require("romdump.src.config.HgssArchives")
local MonCache = require("libs.assets.src.MonCache")
local MonSources = require("romdump.src.config.MonSources")
local ItemSources = require("romdump.src.config.ItemSources")
local MonLayoutPolicy = require("romdump.src.build.recipes.support.MonLayoutPolicy")
local SummarySources = require("romdump.src.config.SummarySources")
local SummaryCache = require("libs.assets.src.SummaryCache")
local Hashing = require("romdump.src.build.Hashing")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

local Mons = {}

local function catalogConfig(version)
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
  local species = {}
  for nativeId = 0, MonSources.BAD_EGG_SPECIES do
    local key = MonSources.speciesKeys[nativeId]
    if key ~= nil then
      species[#species + 1] = { nativeId = nativeId, key = key }
    end
  end
  local forms = {}
  for speciesId = 0, MonSources.BAD_EGG_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil then
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        local malePortrait = MonSources.portraitIds(speciesId, "male", 2, false, form)
        local femalePortrait = MonSources.portraitIds(speciesId, "female", 2, false, form)
        local hasFollower = speciesId >= 1 and speciesId <= MonSources.MAX_SPECIES
        local followerMember = hasFollower and MonSources.followerParamIndex(speciesId, form, false) or nil
        local femaleFollowerMember
        if hasFollower and MonSources.followerFemaleFlags[speciesId] == true then
          femaleFollowerMember = MonSources.followerParamIndex(speciesId, form, true)
        end
        forms[#forms + 1] = {
          speciesId = speciesId,
          speciesKey = speciesKey,
          form = form,
          personalMember = MonSources.resolvePersonalMember(speciesId, form),
          performanceMember = MonSources.performanceMember(speciesId, form),
          iconSelector = MonCache.iconSelector(speciesKey, form, false),
          malePortraitSelector = MonCache.portraitSelector(speciesKey, form, "male", false),
          malePortraitOther = malePortrait.narc == "pokemon_graphics_other",
          malePortraitMember = malePortrait.charMemberId,
          femalePortraitSelector = MonCache.portraitSelector(speciesKey, form, "female", false),
          femalePortraitOther = femalePortrait.narc == "pokemon_graphics_other",
          femalePortraitMember = femalePortrait.charMemberId,
          followerMember = followerMember,
          followerVisualId = followerMember and MonSources.followerVisualId(followerMember) or nil,
          femaleFollowerMember = femaleFollowerMember,
          femaleFollowerVisualId = femaleFollowerMember and MonSources.followerVisualId(femaleFollowerMember) or nil,
        }
      end
    end
  end
  local moveBindings = {}
  for nativeId = 1, MonSources.NUM_MOVES do
    local key = assert(MonSources.moveKeys[nativeId])
    local binding = assert(BattleSources.moveBindings[key])
    moveBindings[#moveBindings + 1] = {
      nativeId = nativeId,
      key = key,
      behavior = binding.key,
    }
  end
  local glyphCodes = {}
  for code in pairs(charmap.glyphs) do
    glyphCodes[#glyphCodes + 1] = code
  end
  table.sort(glyphCodes)
  local glyphs = {}
  for _, code in ipairs(glyphCodes) do
    glyphs[#glyphs + 1] = { code = code, text = charmap.glyphs[code] }
  end
  local controlCodes = {}
  for code in pairs(charmap.controlNames) do
    controlCodes[#controlCodes + 1] = code
  end
  table.sort(controlCodes)
  local textControls = {}
  for _, code in ipairs(controlCodes) do
    textControls[#textControls + 1] = { code = code, name = charmap.controlNames[code] }
  end
  return {
    language = assert(MonSources.versionLanguages[version.id]),
    species = species,
    moves = keyRows(MonSources.moveKeys),
    abilities = keyRows(MonSources.abilityKeys),
    items = keyRows(ItemSources.itemKeys),
    types = keyRows(MonSources.typeKeys),
    damageCategories = keyRows(MonSources.damageCategories),
    eggGroups = keyRows(MonSources.eggGroupKeys),
    growthCurves = keyRows(MonSources.growthKeys),
    evolutionMethods = keyRows(MonSources.evolutionMethods),
    machineMoves = keyRows(ItemSources.machineMoves),
    forms = forms,
    weightMemberId = BattleSources.weightSources.memberId,
    messageBanks = {
      species = MonSources.messageBanks.species,
      moveName = MonSources.messageBanks.moveName,
      moveDescription = MonSources.messageBanks.moveDescription,
      abilityName = MonSources.messageBanks.abilityName,
      abilityDescription = MonSources.messageBanks.abilityDescription,
    },
    messageCounts = {
      species = MonSources.messageCounts.species,
      moveName = MonSources.messageCounts.moves,
      moveDescription = MonSources.messageCounts.moves,
      abilityName = MonSources.messageCounts.abilities,
      abilityDescription = MonSources.messageCounts.abilities,
    },
    moveBindings = moveBindings,
    charmapVersion = FieldMessages.charmapVersion,
    glyphs = glyphs,
    textControls = textControls,
  }
end

local function layoutConfig(version)
  local policy = MonLayoutPolicy.layoutPolicy()
  local icons, portraits = {}, {}
  for speciesId = 0, MonSources.BAD_EGG_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil then
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        icons[#icons + 1] = {
          selector = MonCache.iconSelector(speciesKey, form, false),
          naix = MonSources.iconNaix(speciesId, false, form),
          palette = MonSources.iconPalette(speciesId, form, false),
        }
        for _, facing in ipairs({ 2, 0 }) do
          for _, gender in ipairs({ "male", "female" }) do
            local normal = MonSources.portraitIds(speciesId, gender, facing, false, form)
            for _, shiny in ipairs({ false, true }) do
              local ids = MonSources.portraitIds(speciesId, gender, facing, shiny, form)
              portraits[#portraits + 1] = {
                selector = MonCache.portraitSelector(speciesKey, form, gender, shiny, facing == 0 and "back" or nil),
                speciesId = speciesId,
                form = form,
                facing = facing,
                gender = gender,
                shiny = shiny,
                probeNarc = normal.narc,
                probeMemberId = normal.charMemberId,
                narc = ids.narc,
                charMemberId = ids.charMemberId,
                palMemberId = ids.palMemberId,
              }
            end
          end
        end
      end
      if speciesId >= 1 and speciesId <= MonSources.MAX_SPECIES then
        icons[#icons + 1] = {
          selector = MonCache.iconSelector(speciesKey, 0, true),
          naix = MonSources.iconNaix(speciesId, true, 0),
          palette = MonSources.iconPalette(speciesId, 0, true),
        }
      end
    end
  end
  table.sort(icons, function(left, right)
    return left.selector < right.selector
  end)
  table.sort(portraits, function(left, right)
    return left.selector < right.selector
  end)
  return {
    language = assert(MonSources.versionLanguages[version.id]),
    icons = icons,
    portraits = portraits,
    iconRepresentatives = policy.iconRepresentatives,
    portraitRepresentatives = policy.portraitRepresentatives,
    iconPage = policy.iconPage,
    portraitPage = policy.portraitPage,
    visualsPerPage = policy.visualsPerPage,
    spinda = policy.spinda,
  }
end

-- Summary presentation recipe: Lua-owned composition over generic
-- leaves, finalized by the emit.bundle root `summary`. Leaf results
-- carry only typed projections; the manifest, provenance (dependency
-- records in oracle read order) and marker are assembled here.

local SUMMARY_ASSET_DIR = SummaryCache.assetDir()

local function summaryMember(path, memberId)
  return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
end

local function summaryKebab(name)
  return (name:gsub("%u", "-%0"):lower())
end

local function summaryBallItemKey(ballId)
  local nativeId = ballId <= 16 and ballId or ballId - 17 + 492
  return assert(ItemSources.itemKeys[nativeId], "ball items carry semantic keys")
end

-- Egg front-picture selector for the shared mon portrait visual leaf.
---@param form number
---@return table<string, unknown>
local function summaryEggSelector(form)
  local eggId = assert(MonSources.speciesId("EGG"), "mon sources carry the egg species")
  local ids = MonSources.portraitIds(eggId, "male", 2, false, form)
  return {
    archiveId = ids.narc == "pokemon_graphics_other" and 1 or 0,
    characterMemberId = ids.charMemberId,
    paletteMemberId = ids.palMemberId,
  }
end
Mons.summaryEggSelector = summaryEggSelector

local function summaryEggVisualPath(form)
  local selector = summaryEggSelector(form)
  local stem = selector.archiveId .. "-" .. selector.characterMemberId .. "-" .. selector.paletteMemberId
  return "assets/generated/mon/portrait-visuals/" .. stem .. "-0.g4im"
end

-- Static source reads in oracle execution order, split into the three
-- segments the chrome resolution splices between: backgrounds/stamps/
-- ribbon art (a), resdat header and tables (b), balls/markings/texts/
-- level prefix (c). Labels mirror the oracle dependency names.
local function summaryStaticFactReads()
  local reads = {}
  local ui = SummarySources.archives.ui.path
  local shared = SummarySources.archives.shared.path
  local resdat = SummarySources.archives.resdat.path
  local messages = SummarySources.archives.messages.path
  local function add(segment, label, path, memberId, role)
    reads[#reads + 1] = { segment = segment, label = label, path = path, memberId = memberId, role = role }
  end
  local backgrounds = SummarySources.backgrounds
  add("a", "summary", ui, backgrounds.mainChar, "main-char")
  add("a", "summary", ui, backgrounds.subChar, "sub-char")
  add("a", "summary", ui, backgrounds.palette, "main-palette")
  add("a", "summary", ui, backgrounds.moveChar, "move-char")
  local seenMaps = {}
  for _, groupName in ipairs({ "info", "skills", "performance" }) do
    local selection = SummarySources.groupMaps[groupName]
    local maps = { selection.main, selection.sub }
    if selection.restricted ~= nil then
      maps[#maps + 1] = selection.restricted
    end
    if selection.lockedMain ~= nil then
      maps[#maps + 1] = selection.lockedMain
    end
    for _, map in ipairs(maps) do
      if not seenMaps[map] then
        seenMaps[map] = true
        add("a", "summary", ui, map, "backdrop-" .. map)
      end
    end
  end
  add("a", "summary", ui, backgrounds.detailBacking, "detail-backing")
  add("a", "summary", ui, backgrounds.subChar, "sub-char")
  for _, stamp in ipairs(SummarySources.stamps) do
    add("a", "summary", ui, stamp.member, "stamp-" .. stamp.member)
  end
  add("a", "shared", shared, 136, "ribbon-palette")
  for _, entry in ipairs(SummarySources.ribbons) do
    add("a", "shared", shared, entry.art, "ribbon-" .. entry.key)
  end
  add("b", "resdat", resdat, SummarySources.resdat.header, "chrome-header")
  for _, kind in ipairs({ "char", "palette", "cell", "animation" }) do
    add("b", "resdat", resdat, SummarySources.resdat[kind .. "Table"], "chrome-" .. kind .. "-table")
  end
  local facts = SummarySources.ballIcons
  add("c", "shared", shared, facts.cellMember, "ball-cell")
  add("c", "shared", shared, facts.animationMember, "ball-animation")
  for ballId = 1, #facts.paletteSlots do
    local itemKey = summaryBallItemKey(ballId)
    add("c", "summary", ui, facts.charBase + ballId, "ball-" .. itemKey .. "-char")
    add("c", "summary", ui, facts.paletteBase + facts.paletteSlots[ballId], "ball-" .. itemKey .. "-palette")
  end
  local markings = SummarySources.markings
  add("c", "summary", ui, markings.paletteMember, "marking-palette")
  add("c", "shared", shared, markings.cellMember, "marking-cell")
  add("c", "shared", shared, markings.animationMember, "marking-animation")
  for index, charMember in ipairs(markings.charMembers) do
    add("c", "shared", shared, charMember, "marking-" .. index .. "-char")
  end
  for _, bank in ipairs({
    { id = SummarySources.textBanks.summary, role = "message-bank-302" },
    { id = SummarySources.textBanks.ribbons, role = "message-bank-424" },
    { id = SummarySources.textBanks.months, role = "message-bank-239" },
    { id = SummarySources.textBanks.landmarks, role = "landmark-bank-279" },
    { id = SummarySources.textBanks.giftLandmarks, role = "landmark-bank-281" },
    { id = SummarySources.textBanks.externalLandmarks, role = "landmark-bank-280" },
  }) do
    add("c", "messages", messages, bank.id, bank.role)
  end
  add("c", "font", SummarySources.archives.font.path, SummarySources.levelPrefix.fontMember, "level-prefix")
  return reads
end

local function summaryPerformanceMembers()
  local members = {}
  local seen = {}
  for nativeId = 0, MonSources.BAD_EGG_SPECIES do
    local speciesKey = MonSources.speciesKeys[nativeId]
    if speciesKey ~= nil and speciesKey ~= "EGG" and speciesKey ~= "BAD_EGG" and speciesKey ~= "NONE" then
      local speciesId = assert(MonSources.speciesId(speciesKey), "catalog species resolve")
      assert(SummarySources.performanceArcIdxs[speciesId + 1] ~= nil, "performance covers the species")
      for _, formId in ipairs(MonSources.runtimeForms(speciesId)) do
        local memberId = SummarySources.performanceArcIdxs[speciesId + 1] + formId
        if not seen[memberId] then
          seen[memberId] = true
          members[#members + 1] = memberId
        end
      end
    end
  end
  table.sort(members)
  return members
end

local function summaryPictureSelections()
  local selections = {}
  for nativeId = 0, MonSources.BAD_EGG_SPECIES do
    local speciesKey = MonSources.speciesKeys[nativeId]
    if speciesKey ~= nil and speciesKey ~= "EGG" and speciesKey ~= "BAD_EGG" and speciesKey ~= "NONE" then
      selections[#selections + 1] =
        { key = speciesKey, species = assert(MonSources.speciesId(speciesKey), "catalog species resolve") }
    end
  end
  selections[#selections + 1] = { key = "EGG", species = 0 }
  selections[#selections + 1] = { key = "EGG/f1", species = 0 }
  table.sort(selections, function(left, right)
    return left.key < right.key
  end)
  return selections
end

local SUMMARY_FACTS_CHUNK = 128

---@return string[]
local function summaryLeafNames()
  local names = {}
  local function add(name)
    names[#names + 1] = name
  end
  local seenMaps = {}
  for _, groupName in ipairs({ "info", "skills", "performance" }) do
    local selection = SummarySources.groupMaps[groupName]
    local maps = { selection.main, selection.sub }
    if selection.restricted ~= nil then
      maps[#maps + 1] = selection.restricted
    end
    if selection.lockedMain ~= nil then
      maps[#maps + 1] = selection.lockedMain
    end
    for _, map in ipairs(maps) do
      if not seenMaps[map] then
        seenMaps[map] = true
        add("summary.backdrop-" .. map)
      end
    end
  end
  add("summary.detail-backing")
  for _, stamp in ipairs(SummarySources.stamps) do
    add("summary.stamp-" .. stamp.member)
    if stamp.pressed ~= nil then
      add("summary.stamp-" .. stamp.member .. "-pressed")
    end
  end
  for _, entry in ipairs(SummarySources.ribbons) do
    add("summary.ribbon-" .. entry.key)
  end
  for _, rule in ipairs({ "hp", "exp" }) do
    add("summary.bar-" .. rule .. "-empty")
    add("summary.bar-" .. rule .. "-full")
    add("summary.bar-" .. rule .. "-partials")
    add("summary.bar-" .. rule .. "-track-empty")
    add("summary.bar-" .. rule .. "-track-full")
  end
  for _, roleKey in ipairs({
    "primaryCursor",
    "performance",
    "leaves",
    "ribbonControls",
    "statusIcons",
    "pokerusInfected",
    "shinyCured",
  }) do
    add("summary.chrome-" .. roleKey)
  end
  local ballFacts = SummarySources.ballIcons
  for ballId = 1, #ballFacts.paletteSlots do
    add("summary.ball-" .. summaryBallItemKey(ballId))
  end
  for index in ipairs(SummarySources.markings.charMembers) do
    add("summary.marking-" .. index .. "-unset")
    add("summary.marking-" .. index .. "-set")
  end
  for _, bankId in ipairs({
    SummarySources.textBanks.summary,
    SummarySources.textBanks.ribbons,
    SummarySources.textBanks.months,
    SummarySources.textBanks.landmarks,
    SummarySources.textBanks.giftLandmarks,
    SummarySources.textBanks.externalLandmarks,
    SummarySources.textBanks.moveNames,
  }) do
    add("summary.messages-" .. bankId)
  end
  add("summary.palette")
  add("summary.pictures")
  add("summary.egg-f0")
  add("summary.egg-f1")
  add("summary.level-prefix")
  local staticReads = summaryStaticFactReads()
  for chunk = 0, math.floor((#staticReads - 1) / SUMMARY_FACTS_CHUNK) do
    add("summary.facts-static-" .. chunk)
  end
  local performanceMembers = summaryPerformanceMembers()
  for chunk = 0, math.floor((#performanceMembers - 1) / SUMMARY_FACTS_CHUNK) do
    add("summary.facts-performance-" .. chunk)
  end
  add("summary.facts-dex")
  return names
end
Mons.summaryLeafNames = summaryLeafNames

local function summaryFamilies(version)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local uiPath = SummarySources.archives.ui.path
  local sharedPath = SummarySources.archives.shared.path
  local resdatPath = SummarySources.archives.resdat.path
  local messagesPath = SummarySources.archives.messages.path
  local backgrounds = SummarySources.backgrounds

  local function screenFamily(name, charMemberId, screenMemberId, imageName, extra)
    local parameters = { transparentZero = true, backdrop = false }
    if extra ~= nil then
      for key, value in pairs(extra) do
        parameters[key] = value
      end
    end
    add({
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = summaryMember(uiPath, charMemberId),
        palette = summaryMember(uiPath, backgrounds.palette),
        screen = summaryMember(uiPath, screenMemberId),
      },
      parameters = parameters,
      outputs = { image = { kind = "file", path = SUMMARY_ASSET_DIR .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end

  local seenMaps = {}
  for _, groupName in ipairs({ "info", "skills", "performance" }) do
    local selection = SummarySources.groupMaps[groupName]
    local entries = {
      { map = selection.main, main = true },
      { map = selection.sub, main = false },
    }
    if selection.restricted ~= nil then
      entries[#entries + 1] = { map = selection.restricted, main = false }
    end
    if selection.lockedMain ~= nil then
      entries[#entries + 1] = { map = selection.lockedMain, main = true }
    end
    for _, entry in ipairs(entries) do
      if not seenMaps[entry.map] then
        seenMaps[entry.map] = true
        screenFamily(
          "summary.backdrop-" .. entry.map,
          entry.main and backgrounds.mainChar or backgrounds.subChar,
          entry.map,
          "backdrop-" .. entry.map
        )
      end
    end
  end
  screenFamily("summary.detail-backing", backgrounds.moveChar, backgrounds.detailBacking, "detail-backing")

  for _, stamp in ipairs(SummarySources.stamps) do
    screenFamily("summary.stamp-" .. stamp.member, backgrounds.subChar, stamp.member, "stamp-" .. stamp.member)
    if stamp.pressed ~= nil then
      local columns = stamp.width / 8
      local edits = {}
      for row = stamp.pressed.row, stamp.pressed.row + stamp.pressed.rows - 1 do
        for column = 0, columns - 1 do
          edits[#edits + 1] = { index = row * columns + column, palette = stamp.pressed.palette }
        end
      end
      screenFamily(
        "summary.stamp-" .. stamp.member .. "-pressed",
        backgrounds.subChar,
        stamp.member,
        "stamp-" .. stamp.member .. "-pressed",
        { edits = edits }
      )
    end
  end

  local function tilesFamily(name, charRef, paletteRef, widthTiles, heightTiles, entries, imageName)
    add({
      name = name,
      operation = "nitro.g2d.tiles",
      sources = { character = charRef, palette = paletteRef },
      parameters = { widthTiles = widthTiles, heightTiles = heightTiles, entries = entries },
      outputs = { image = { kind = "file", path = SUMMARY_ASSET_DIR .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end

  for _, entry in ipairs(SummarySources.ribbons) do
    local entries = {}
    for tile = 0, 15 do
      entries[#entries + 1] = {
        sourceIndex = tile,
        destX = tile % 4,
        destY = math.floor(tile / 4),
        bank = entry.palette,
      }
    end
    tilesFamily(
      "summary.ribbon-" .. entry.key,
      summaryMember(sharedPath, entry.art),
      summaryMember(sharedPath, 136),
      4,
      4,
      entries,
      "ribbon-" .. entry.key
    )
  end

  for _, rule in ipairs({ "hp", "exp" }) do
    local spec = SummarySources.bars[rule]
    local charMemberId = backgrounds[spec.charBlock]
    local base = spec.runs[rule == "hp" and "high" or "fill"]
    local function strip(name, columns, tile)
      local entries = {}
      for column = 0, columns - 1 do
        entries[#entries + 1] = {
          sourceIndex = tile,
          destX = column,
          destY = 0,
          bank = spec.paletteBank,
        }
      end
      tilesFamily(
        "summary.bar-" .. rule .. "-" .. name,
        summaryMember(uiPath, charMemberId),
        summaryMember(uiPath, backgrounds.palette),
        columns,
        1,
        entries,
        rule .. "-" .. name
      )
    end
    strip("empty", 1, base)
    strip("full", 1, base + 8)
    do
      local entries = {}
      for column = 0, 6 do
        entries[#entries + 1] = {
          sourceIndex = base + 1 + column,
          destX = column,
          destY = 0,
          bank = spec.paletteBank,
        }
      end
      tilesFamily(
        "summary.bar-" .. rule .. "-partials",
        summaryMember(uiPath, charMemberId),
        summaryMember(uiPath, backgrounds.palette),
        7,
        1,
        entries,
        rule .. "-partials"
      )
    end
    strip("track-empty", spec.columns, base)
    strip("track-full", spec.columns, base + 8)
  end

  local uiNarcId = HgssArchives.resolve(SummarySources.archives.ui.symbol, version.id).narcId
  local sharedNarcId = HgssArchives.resolve(SummarySources.archives.shared.symbol, version.id).narcId
  for _, roleKey in ipairs({
    "primaryCursor",
    "performance",
    "leaves",
    "ribbonControls",
    "statusIcons",
    "pokerusInfected",
    "shinyCured",
  }) do
    local inventory = SummarySources.chromeResources[roleKey]
    local names = {}
    for name in pairs(inventory.sequences) do
      names[#names + 1] = name
    end
    table.sort(names)
    local sequences = {}
    for _, name in ipairs(names) do
      local selection = inventory.sequences[name]
      local sequence, bank
      if type(selection) == "number" then
        sequence = selection
        bank = inventory.paletteBank
      else
        sequence = selection.sequence
        bank = selection.paletteBank or inventory.paletteBank
      end
      assert(
        type(sequence) == "number" and type(bank) == "number",
        "summary chrome inventory carries a sequence selection"
      )
      sequences[#sequences + 1] = {
        sequenceId = sequence,
        paletteOverride = bank,
        name = summaryKebab(name),
      }
    end
    add({
      name = "summary.chrome-" .. roleKey,
      operation = "nitro.g2d.resdat_frames",
      sources = {
        characterList = summaryMember(resdatPath, SummarySources.resdat.charTable),
        paletteList = summaryMember(resdatPath, SummarySources.resdat.paletteTable),
        cellList = summaryMember(resdatPath, SummarySources.resdat.cellTable),
        animationList = summaryMember(resdatPath, SummarySources.resdat.animationTable),
        header = summaryMember(resdatPath, SummarySources.resdat.header),
        archive = { kind = "rom_file", path = uiPath },
        archiveB = { kind = "rom_file", path = sharedPath },
      },
      parameters = {
        setIndex = inventory.resourceSet,
        expectedNarcId = uiNarcId,
        expectedNarcIdB = sharedNarcId,
        sequences = sequences,
      },
      outputs = {
        frames = {
          kind = "id",
          directory = SUMMARY_ASSET_DIR .. "/",
          separator = "-",
          suffix = ".g4im",
          minDigits = 0,
          idBase = 0,
        },
      },
      size = "normal",
    })
  end

  local function animationFamily(name, sources, sequenceId, imageName)
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = sources,
      parameters = { sequenceId = sequenceId, frameIds = { 0 }, paletteOverride = 0 },
      outputs = {
        frames = { kind = "file", file = SUMMARY_ASSET_DIR .. "/" .. imageName .. ".g4im" },
      },
      size = "normal",
    })
  end

  local ballFacts = SummarySources.ballIcons
  for ballId = 1, #ballFacts.paletteSlots do
    local itemKey = summaryBallItemKey(ballId)
    animationFamily("summary.ball-" .. itemKey, {
      character = summaryMember(uiPath, ballFacts.charBase + ballId),
      palette = summaryMember(uiPath, ballFacts.paletteBase + ballFacts.paletteSlots[ballId]),
      cells = summaryMember(sharedPath, ballFacts.cellMember),
      animation = summaryMember(sharedPath, ballFacts.animationMember),
    }, ballFacts.sequence, "ball-" .. (itemKey:lower():gsub("_", "-")))
  end

  local markings = SummarySources.markings
  for index, charMemberId in ipairs(markings.charMembers) do
    local sources = {
      character = summaryMember(sharedPath, charMemberId),
      palette = summaryMember(uiPath, markings.paletteMember),
      cells = summaryMember(sharedPath, markings.cellMember),
      animation = summaryMember(sharedPath, markings.animationMember),
    }
    animationFamily(
      "summary.marking-" .. index .. "-unset",
      sources,
      markings.unsetSequence,
      "marking" .. index .. "-unset"
    )
    animationFamily("summary.marking-" .. index .. "-set", sources, markings.setSequence, "marking" .. index .. "-set")
  end

  local function messageCharmap()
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

  for _, bankId in ipairs({
    SummarySources.textBanks.summary,
    SummarySources.textBanks.ribbons,
    SummarySources.textBanks.months,
    SummarySources.textBanks.landmarks,
    SummarySources.textBanks.giftLandmarks,
    SummarySources.textBanks.externalLandmarks,
    SummarySources.textBanks.moveNames,
  }) do
    add({
      name = "summary.messages-" .. bankId,
      operation = "hgss.message_entries",
      sources = { archive = summaryMember(messagesPath, bankId) },
      parameters = {
        charmapVersion = FieldMessages.charmapVersion,
        charmap = messageCharmap(),
      },
      outputs = {},
      size = "normal",
    })
  end

  local paletteEntries = {}
  for entry = 0, 15 do
    paletteEntries[#paletteEntries + 1] = entry
  end
  add({
    name = "summary.palette",
    operation = "nitro.g2d.palette",
    sources = { palette = summaryMember(uiPath, backgrounds.palette) },
    parameters = { banks = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }, entries = paletteEntries },
    outputs = {},
    size = "normal",
  })

  add({
    name = "summary.pictures",
    operation = "nitro.g2d.picture_tracks",
    sources = {
      metadata = { kind = "rom_file", path = SummarySources.archives.metadata.path },
      motion = { kind = "rom_file", path = SummarySources.archives.motion.path },
    },
    parameters = { selections = summaryPictureSelections() },
    outputs = {},
    size = "normal",
  })

  for form = 0, 1 do
    local selector = summaryEggSelector(form)
    add({
      name = "summary.egg-f" .. form,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = 80,
        height = 80,
        layers = {
          {
            kind = "asset",
            asset = {
              job = {
                family = "mon-portrait-visual",
                selector = "mon-portrait-visual:"
                  .. selector.archiveId
                  .. ":"
                  .. selector.characterMemberId
                  .. ":"
                  .. selector.paletteMemberId,
              },
              path = summaryEggVisualPath(form),
            },
            composition = "replace",
          },
        },
      },
      outputs = {
        image = { kind = "file", path = SUMMARY_ASSET_DIR .. "/egg-f" .. form .. ".g4im" },
      },
      size = "normal",
    })
  end

  local levelEntries = {}
  for tile = 0, SummarySources.levelPrefix.tiles - 1 do
    levelEntries[#levelEntries + 1] = {
      sourceIndex = SummarySources.levelPrefix.tile + tile,
      destX = tile,
      destY = 0,
      bank = SummarySources.textRoles.bank,
    }
  end
  tilesFamily(
    "summary.level-prefix",
    summaryMember(SummarySources.archives.font.path, SummarySources.levelPrefix.fontMember),
    summaryMember(uiPath, backgrounds.palette),
    SummarySources.levelPrefix.tiles,
    1,
    levelEntries,
    "level-prefix"
  )

  local function factsFamily(name, selections, maxValueBytes)
    local parameters = { facts = selections }
    if maxValueBytes ~= nil then
      parameters.maxValueBytes = maxValueBytes
    end
    add({
      name = name,
      operation = "hgss.source_facts",
      sources = {},
      parameters = parameters,
      outputs = {},
      size = "normal",
    })
  end

  local staticReads = summaryStaticFactReads()
  for chunkStart = 1, #staticReads, SUMMARY_FACTS_CHUNK do
    local selections = {}
    for offset = 0, SUMMARY_FACTS_CHUNK - 1 do
      local read = staticReads[chunkStart + offset]
      if read == nil then
        break
      end
      selections[#selections + 1] = {
        role = "fact-" .. offset,
        source = summaryMember(read.path, read.memberId),
      }
    end
    factsFamily("summary.facts-static-" .. math.floor((chunkStart - 1) / SUMMARY_FACTS_CHUNK), selections)
  end

  local performanceMembers = summaryPerformanceMembers()
  for chunkStart = 1, #performanceMembers, SUMMARY_FACTS_CHUNK do
    local selections = {}
    for offset = 0, SUMMARY_FACTS_CHUNK - 1 do
      local memberId = performanceMembers[chunkStart + offset]
      if memberId == nil then
        break
      end
      selections[#selections + 1] = {
        role = "member-" .. memberId,
        source = summaryMember(SummarySources.archives.performance.path, memberId),
        values = true,
      }
    end
    factsFamily("summary.facts-performance-" .. math.floor((chunkStart - 1) / SUMMARY_FACTS_CHUNK), selections, 4096)
  end

  factsFamily("summary.facts-dex", {
    {
      role = "dex-order",
      source = summaryMember(SummarySources.archives.dexOrder.path, 0),
      values = true,
    },
  }, 1024)

  return families
end

function Mons.families(version)
  local function source(alias)
    return { kind = "rom_file", path = HgssArchives.resolve(alias, version.id).path }
  end
  local sources = {
    personal = source("personal"),
    performance = source("performance"),
    growthTables = source("growth_tables"),
    levelUpMoves = source("level_up_moves"),
    evolutions = source("evolutions"),
    moves = source("moves"),
    messages = source("messages"),
    followerParams = source("follower_params"),
    pokemonGraphics = source("pokemon_graphics"),
    pokemonGraphicsOther = source("pokemon_graphics_other"),
    weights = { kind = "rom_file", path = BattleSources.weightSources.path },
  }
  local layoutSources = {
    pokemonIcons = source("pokemon_icons"),
    pokemonGraphics = source("pokemon_graphics"),
    pokemonGraphicsOther = source("pokemon_graphics_other"),
  }
  local iconPageSources = { pokemonIcons = source("pokemon_icons") }
  local portraitPageSources = {
    pokemonGraphics = source("pokemon_graphics"),
    pokemonGraphicsOther = source("pokemon_graphics_other"),
  }
  local families = {
    {
      name = "mon-catalog",
      operation = "hgss.mon_catalog",
      sources = sources,
      parameters = { versionId = version.id, sourceConfig = catalogConfig(version) },
      outputs = {
        catalog = { kind = "file", path = MonCache.catalogPath() },
        marker = { kind = "file", path = MonCache.catalogMarkerPath() },
      },
      size = "jumbo",
    },
    {
      name = "mon-layout",
      operation = "hgss.mon_layout",
      sources = layoutSources,
      parameters = { versionId = version.id, sourceConfig = layoutConfig(version) },
      outputs = {
        icons = { kind = "file", path = MonCache.iconManifestPath() },
        portraits = { kind = "file", path = MonCache.portraitManifestPath() },
        marker = { kind = "file", path = MonCache.layoutMarkerPath() },
        sourceIndex = { kind = "file", path = "data/generated/producer/mon-layout/index.lua" },
        iconPages = {
          kind = "id",
          directory = "data/generated/producer/mon-layout/icons/",
          suffix = ".lua",
          minDigits = 0,
        },
        portraitPages = {
          kind = "id",
          directory = "data/generated/producer/mon-layout/portraits/",
          suffix = ".lua",
          minDigits = 0,
        },
      },
      size = "jumbo",
    },
    {
      name = "mon-icon-visual",
      operation = "hgss.mon_icon_visual",
      sources = iconPageSources,
      parameters = {},
      outputs = {
        frames = { kind = "id", directory = "assets/generated/mon/icon-visuals/", suffix = ".g4im" },
      },
      size = "normal",
    },
    {
      name = "mon-portrait-visual",
      operation = "hgss.mon_portrait_visual",
      sources = portraitPageSources,
      parameters = {},
      outputs = {
        frames = { kind = "id", directory = "assets/generated/mon/portrait-visuals/", suffix = ".g4im" },
        indices = { kind = "id", directory = "assets/generated/mon/portrait-visuals/", suffix = ".r8" },
        palettes = { kind = "id", directory = "assets/generated/mon/portrait-visuals/", suffix = ".rgb555" },
      },
      size = "normal",
    },
    {
      name = "mon-icon-page.pack",
      operation = "hgss.mon_page_pack",
      sources = {},
      parameters = { portraits = false },
      outputs = {
        image = { kind = "id", directory = "assets/generated/mon/icons/", suffix = ".g4im" },
      },
      size = "jumbo",
    },
    {
      name = "mon-portrait-page.pack",
      operation = "hgss.mon_page_pack",
      sources = {},
      parameters = { portraits = true },
      outputs = {
        image = { kind = "id", directory = "assets/generated/mon/portraits/", suffix = ".g4im" },
        indices = { kind = "id", directory = "assets/generated/mon/portraits/", suffix = ".indices.r8" },
        palettes = { kind = "id", directory = "assets/generated/mon/portraits/", suffix = ".palettes.rgb555" },
      },
      size = "jumbo",
    },
    {
      name = "mon-icon-page",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        marker = { kind = "id", directory = "data/generated/mon/icon-pages/", suffix = ".complete" },
      },
      size = "normal",
    },
    {
      name = "mon-portrait-page",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        marker = { kind = "id", directory = "data/generated/mon/portrait-pages/", suffix = ".complete" },
      },
      size = "normal",
    },
    {
      name = "mon-summary",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        index = { kind = "file", path = MonCache.indexPath() },
        provenance = { kind = "file", path = MonCache.provenancePath() },
        marker = { kind = "file", path = MonCache.markerPath() },
      },
      size = "normal",
    },
  }
  for _, family in ipairs(summaryFamilies(version)) do
    families[#families + 1] = family
  end
  families[#families + 1] = {
    name = "summary",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = SummaryCache.manifestPath() },
      provenance = { kind = "file", path = SummaryCache.provenancePath() },
      marker = { kind = "file", path = SummaryCache.markerPath() },
    },
    size = "normal",
  }
  return families
end

-- Tagged literal encoding consumed by the bundle finalizer bridge.
local function monLiteral(value)
  local valueType = type(value)
  if valueType == "boolean" or valueType == "number" or valueType == "string" then
    return { kind = valueType, value = value }
  end
  assert(valueType == "table", "mon finalize contains an unsupported literal value")
  local keys = {}
  for key in pairs(value) do
    assert(type(key) == "number" or type(key) == "string", "mon finalize has an unsupported table key")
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
      value = monLiteral(value[key]),
    }
  end
  return { kind = "table", entries = entries }
end

local function sortedReferences(paths)
  local seen, references = {}, {}
  for _, path in ipairs(paths) do
    if not seen[path] then
      seen[path] = true
      references[#references + 1] = path
    end
  end
  table.sort(references)
  return references
end

-- Page roots emit only their marker; the page image (and portrait
-- sidecars) are pack-leaf outputs referenced from the committed closure.
local function pageMarker(markers, pageIds, pageId, kind)
  for position, candidate in ipairs(pageIds) do
    if candidate == pageId then
      return assert(
        markers[position],
        "mon " .. kind .. " page marker is absent from the adopted layout: " .. tostring(pageId)
      )
    end
  end
  error("mon " .. kind .. " page is absent from the adopted layout: " .. tostring(pageId), 0)
end

function Mons.buildMonIconPageFinalize(layout, pageId)
  local marker = pageMarker(layout.iconPageMarkers, layout.iconPageIds, pageId, "icon")
  return {
    records = { { role = "marker", kind = "bytes", value = marker } },
    references = sortedReferences({ MonCache.iconPagePath(pageId) }),
  }
end

function Mons.buildMonPortraitPageFinalize(layout, pageId)
  local marker = pageMarker(layout.portraitPageMarkers, layout.portraitPageIds, pageId, "portrait")
  return {
    records = { { role = "marker", kind = "bytes", value = marker } },
    references = sortedReferences({
      MonCache.portraitPagePath(pageId),
      MonCache.portraitIndexPagePath(pageId),
      MonCache.portraitPalettePagePath(pageId),
    }),
  }
end

function Mons.buildMonSummaryFinalize(catalogHash, layout, versionId)
  local MonCacheWriter = require("romdump.src.build.recipes.support.MonCacheWriter")
  local version = {
    id = versionId,
    language = assert(MonSources.versionLanguages[versionId], "mon summary version is unknown"),
  }
  local index = MonCacheWriter.buildIndex(version, catalogHash, layout.iconPageMarkers, layout.portraitPageMarkers)
  local marker = MonCacheWriter.summaryMarker(index)
  -- The ROM identity rides the page markers (the layout binds them to
  -- the verified source), never the version table's catalogued sha1.
  local firstMarker = layout.iconPageMarkers[1] or layout.portraitPageMarkers[1]
  local romSha1 = assert(firstMarker:match("^[^:]+:([^:]+):.+"), "mon page markers carry no ROM identity")
  local provenance = {
    schema = "g4-mon-provenance-v1",
    source = MonSources.provenance,
    rom = { version = versionId, sha1 = romSha1 },
  }
  local references = {
    MonCache.catalogPath(),
    MonCache.iconManifestPath(),
    MonCache.portraitManifestPath(),
  }
  for _, pageId in ipairs(layout.iconPageIds) do
    references[#references + 1] = MonCache.iconPagePath(pageId)
    references[#references + 1] = MonCache.iconPageMarkerPath(pageId)
  end
  for _, pageId in ipairs(layout.portraitPageIds) do
    references[#references + 1] = MonCache.portraitPagePath(pageId)
    references[#references + 1] = MonCache.portraitIndexPagePath(pageId)
    references[#references + 1] = MonCache.portraitPalettePagePath(pageId)
    references[#references + 1] = MonCache.portraitPageMarkerPath(pageId)
  end
  return {
    records = {
      { role = "index", kind = "lua", value = monLiteral(index) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = monLiteral(provenance) },
    },
    references = sortedReferences(references),
  }
end

-- Reconstructs oracle tokenizer records from one normalized
-- message_entries word stream (same reconstruction the menu recipes use).
local function summaryTokenize(words)
  local tokens = {}
  local index = 1
  while index <= #words do
    local word = words[index]
    if word == 0xFFFF then
      local kind = assert(words[index + 1], "summary message token is truncated")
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
        local control = assert(words[index + 2], "summary message control is truncated")
        local argumentCount = assert(words[index + 3], "summary message control is truncated")
        local args = {}
        for offset = 1, argumentCount do
          args[offset] = assert(words[index + 3 + offset], "summary message argument is truncated")
        end
        tokens[#tokens + 1] = {
          kind = FieldMessageText.controlKind(control),
          control = control,
          name = FieldMessageText.controlName(control),
          args = args,
        }
        index = index + 4 + argumentCount
      elseif kind == 6 then
        local length = assert(words[index + 2], "summary trainer name is truncated")
        tokens[#tokens + 1] = { kind = "substitution", control = FieldMessageText.TRNAME, name = "TRNAME", args = {} }
        index = index + 3 + length
      elseif kind == 7 then
        tokens[#tokens + 1] = {
          kind = "unsupported_control",
          control = assert(words[index + 2], "summary message control is truncated"),
          args = {},
        }
        index = index + 3
      else
        error("summary message token kind is unknown: " .. tostring(kind))
      end
    else
      local text = charmap.glyphs[word]
      assert(text ~= nil, "summary message glyph is absent from the charmap")
      tokens[#tokens + 1] = { kind = "glyph", code = word, text = text }
      index = index + 1
    end
  end
  return tokens
end

local function summaryLowerMessage(tokens, _, _)
  local segments = {}
  local pending = {}
  local alignment = nil
  local function flush()
    if #pending > 0 then
      segments[#segments + 1] = { kind = "text", value = table.concat(pending) }
      pending = {}
    end
  end
  for position, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "glyph" then
      pending[#pending + 1] = token.text
    elseif token.kind == "line_break" then
      flush()
      segments[#segments + 1] = { kind = "lineBreak" }
    elseif token.kind == "prompt_break" then
      flush()
      segments[#segments + 1] = { kind = "lineBreak", flow = "prompt" }
    elseif token.kind == "page_break" then
      flush()
      segments[#segments + 1] = { kind = "lineBreak", flow = "page" }
    elseif token.kind == "substitution" then
      local selection = SummarySources.substitutions[token.control]
      assert(selection ~= nil, "summary text carries an unmapped substitution")
      flush()
      local field = 0
      if token.args ~= nil and token.args[1] ~= nil then
        field = token.args[1]
      end
      segments[#segments + 1] = { kind = selection.role, field = field }
    elseif token.kind == "style" then
      assert(token.control == 0xFF00 and token.args ~= nil and #token.args == 1, "unsupported summary style")
      flush()
      segments[#segments + 1] = { kind = "color", color = token.args[1] }
    elseif token.kind == "unsupported_control" and token.control == 0x0205 then
      assert(position == 1 and alignment == nil, "summary alignment control is misplaced")
      alignment = "center"
    else
      error("summary carries an unsupported token: " .. tostring(token.kind))
    end
  end
  flush()
  if #segments == 0 then
    return nil, nil
  end
  if #segments == 1 and segments[1].kind == "text" and (alignment == nil or alignment == "center") then
    return { label = segments[1].value }, nil
  end
  return { template = { segments = segments, alignment = alignment } }, alignment
end

local function summaryJoinDisplayText(record, what)
  assert(record ~= nil, what .. " carries no text")
  if record.label ~= nil then
    return record.label
  end
  assert(record.template ~= nil, what .. " carries no text")
  local parts = {}
  for _, segment in ipairs(record.template.segments) do
    if segment.kind == "text" then
      parts[#parts + 1] = segment.value
    elseif segment.kind == "lineBreak" and segment.flow == nil then
      parts[#parts + 1] = "\n"
    else
      error(what .. " carries a non-display segment")
    end
  end
  return table.concat(parts)
end

local function summaryIsBlankRecord(record)
  if record.label ~= nil then
    return record.label:match("^%s*$") ~= nil
  end
  local template = record.template
  if template == nil then
    return true
  end
  for _, segment in ipairs(template.segments) do
    if segment.kind == "text" then
      if segment.value:match("%S") ~= nil then
        return false
      end
    else
      return false
    end
  end
  return true
end

local function summaryFactBytes(fact)
  assert(fact.values ~= nil, "summary fact carries no values")
  local parts = {}
  for index, byte in ipairs(fact.values) do
    parts[index] = string.char(byte)
  end
  return table.concat(parts)
end

local function summaryLowerWindowRow(row, ink)
  local pane
  if row.bg == "bg4" then
    pane = "sub"
  elseif row.bg == "bg1" then
    pane = "main"
  else
    error("summary window template names no background engine")
  end
  assert(type(row.palette) == "number", "summary window template carries no palette slot")
  return {
    pane = pane,
    rect = { x = row.x * 8, y = row.y * 8, width = row.width * 8, height = row.height * 8 },
    palette = row.palette,
    ink = ink,
  }
end

function Mons.buildSummaryFinalize(results, catalog, layout, romSha1, versionId)
  local SummaryAssetSchema = require("libs.assets.src.SummaryAssetSchema")
  local function resultOf(name)
    return assert(results[name], "summary leaf result missing: " .. name)
  end
  local function visualOf(name)
    local result = resultOf(name)
    return { image = result.path, width = result.width, height = result.height }
  end

  -- Provenance facts in recipe read order.
  local staticReads = summaryStaticFactReads()
  local staticFacts = {}
  for chunk = 0, math.floor((#staticReads - 1) / SUMMARY_FACTS_CHUNK) do
    for offset, fact in ipairs(resultOf("summary.facts-static-" .. chunk).facts) do
      assert(fact.role == "fact-" .. (offset - 1), "summary static facts are out of order")
      staticFacts[#staticFacts + 1] = fact
    end
  end
  assert(#staticFacts == #staticReads, "summary static facts do not cover the read inventory")

  local performanceFacts = {}
  for chunk = 0, math.floor((#summaryPerformanceMembers() - 1) / SUMMARY_FACTS_CHUNK) do
    for _, fact in ipairs(resultOf("summary.facts-performance-" .. chunk).facts) do
      performanceFacts[fact.role] = fact
    end
  end
  local dexFact = assert(resultOf("summary.facts-dex").facts[1], "summary dex fact is missing")

  -- Semantic layout (pure config lowering).
  local groups = {}
  for _, name in ipairs({ "info", "skills", "performance" }) do
    local selection = SummarySources.groupMaps[name]
    if name == "performance" then
      groups[name] = {
        main = { map = selection.main, locked = selection.lockedMain },
        sub = { normal = selection.sub },
      }
    else
      groups[name] = {
        main = { map = selection.main },
        sub = { normal = selection.sub, restricted = selection.restricted },
      }
    end
  end

  local fixed = {}
  assert(#SummarySources.fixedRoles == #SummarySources.fixedWindows, "fixed role inventory drifts")
  for index, row in ipairs(SummarySources.fixedWindows) do
    local name = SummarySources.fixedRoles[index]
    assert(type(name) == "string" and name ~= "", "fixed role is unnamed")
    assert(fixed[name] == nil, "fixed role is duplicated")
    fixed[name] = summaryLowerWindowRow(row, "ordinary")
  end
  local groupWindows = {}
  for _, name in ipairs({ "info", "skills", "performance" }) do
    local rows = SummarySources.groupWindows[name]
    local roles = SummarySources.groupRoles[name]
    local main, sub = {}, {}
    local mainPosition, subPosition = 1, 1
    for _, row in ipairs(rows) do
      if row.bg == "bg4" then
        local role = roles.sub[subPosition]
        assert(role ~= nil, "group role inventory drifts")
        sub[role] = summaryLowerWindowRow(row, role == "switchLabel" and "ordinary" or "dark")
        subPosition = subPosition + 1
      elseif row.bg == "bg1" then
        local role = roles.main[mainPosition]
        assert(role ~= nil, "group role inventory drifts")
        main[role] = summaryLowerWindowRow(row, "dark")
        mainPosition = mainPosition + 1
      else
        error("summary window template names no background engine")
      end
    end
    assert(mainPosition == #roles.main + 1 and subPosition == #roles.sub + 1, "group roles drift")
    groupWindows[name] = { main = main, sub = sub }
  end
  local windows = { fixed = fixed, groups = groupWindows }

  local visuals = {}
  local seenMaps = {}
  for _, groupName in ipairs({ "info", "skills", "performance" }) do
    local selection = SummarySources.groupMaps[groupName]
    local maps = { selection.main, selection.sub }
    if selection.restricted ~= nil then
      maps[#maps + 1] = selection.restricted
    end
    if selection.lockedMain ~= nil then
      maps[#maps + 1] = selection.lockedMain
    end
    for _, map in ipairs(maps) do
      if not seenMaps[map] then
        seenMaps[map] = true
        visuals["backdrop" .. map] = visualOf("summary.backdrop-" .. map)
      end
    end
  end
  visuals.detailBacking = visualOf("summary.detail-backing")
  for _, stamp in ipairs(SummarySources.stamps) do
    local visual = visualOf("summary.stamp-" .. stamp.member)
    visuals["stamp" .. stamp.member] = visual
    if stamp.pressed ~= nil then
      visuals["stamp" .. stamp.member .. "Pressed"] = visualOf("summary.stamp-" .. stamp.member .. "-pressed")
    end
  end
  for _, entry in ipairs(SummarySources.ribbons) do
    local visual = visualOf("summary.ribbon-" .. entry.key)
    visuals["ribbonArt_" .. entry.key] = visual
  end

  -- Palette banks (text roles, bar inks, palettes section).
  local paletteResult = resultOf("summary.palette")
  local banks = {}
  for bank = 0, 15 do
    banks[bank] = {}
  end
  for _, entry in ipairs(paletteResult.entries) do
    -- Palette entry indices are absolute across banks (16 colors each).
    banks[entry.bank][entry.index - entry.bank * 16] = { r = entry.r, g = entry.g, b = entry.b, a = entry.a }
  end
  local function bankColor(bank, slot)
    local color = banks[bank] and banks[bank][slot]
    assert(color ~= nil, "summary palette slot is unavailable")
    return color
  end
  local textConfig = SummarySources.textRoles
  local textBank = {}
  for slot = 0, 15 do
    textBank[slot] = bankColor(textConfig.bank, slot)
  end
  local textRoles = {}
  local function textRole(slots, _)
    assert(type(slots) == "table" and #slots == 3, "summary text role keeps a triple")
    local colors = {}
    for position, slot in ipairs(slots) do
      local color = textBank[slot]
      assert(color ~= nil, "summary text role slot is unavailable")
      colors[position] = { r = color.r, g = color.g, b = color.b, a = position == 3 and 0 or 255 }
    end
    return { foreground = colors[1], shadow = colors[2], background = colors[3] }
  end
  for name, slots in pairs(textConfig.inks) do
    textRoles[name] = textRole(slots, name)
  end
  for color = 0, textConfig.messageColors - 1 do
    textRoles["slot" .. color] = textRole({ 2 * color + 1, 2 * color + 2, 0 }, "message color")
  end
  for slot, ink in pairs(textConfig.windowSlots) do
    assert(textRoles[ink] ~= nil, "summary window slot binds an unknown ink")
    textRoles["slot" .. slot] = textRoles[ink]
  end
  local function checkWindowRole(window)
    assert(textRoles["slot" .. window.palette] ~= nil, "summary window palette slot unresolved")
    assert(textRoles[window.ink] ~= nil, "summary window ink unresolved")
  end
  for _, window in pairs(windows.fixed) do
    checkWindowRole(window)
  end
  for _, panes in pairs(windows.groups) do
    for _, roleset in pairs(panes) do
      for _, window in pairs(roleset) do
        checkWindowRole(window)
      end
    end
  end

  local palettes = { banks = {} }
  for bank = 0, 15 do
    local colors = {}
    for slot = 0, 15 do
      local color = bankColor(bank, slot)
      colors[slot + 1] = { r = color.r, g = color.g, b = color.b, a = 255 }
    end
    palettes.banks["bg" .. bank] = colors
  end

  -- Bars.
  local bars = {}
  for _, rule in ipairs({ "hp", "exp" }) do
    local spec = SummarySources.bars[rule]
    visuals[rule .. "-empty"] = visualOf("summary.bar-" .. rule .. "-empty")
    visuals[rule .. "-full"] = visualOf("summary.bar-" .. rule .. "-full")
    visuals[rule .. "-partials"] = visualOf("summary.bar-" .. rule .. "-partials")
    local colors
    if rule == "hp" then
      local function ink(slot)
        local color = bankColor(spec.paletteBank, slot)
        return { r = color.r, g = color.g, b = color.b }
      end
      colors = {
        high = ink(spec.inkSlots.high),
        low = ink(spec.inkSlots.low),
        critical = ink(spec.inkSlots.critical),
      }
    else
      local fillColor = bankColor(spec.paletteBank, spec.inkSlots.fill)
      local fill = { r = fillColor.r, g = fillColor.g, b = fillColor.b }
      colors = {
        high = { r = fill.r, g = fill.g, b = fill.b },
        low = { r = fill.r, g = fill.g, b = fill.b },
        critical = { r = fill.r, g = fill.g, b = fill.b },
      }
    end
    bars[rule] = {
      length = spec.length,
      origin = { x = spec.origin.x, y = spec.origin.y },
      colors = colors,
      empty = visualOf("summary.bar-" .. rule .. "-track-empty"),
      full = visualOf("summary.bar-" .. rule .. "-track-full"),
      partials = visuals[rule .. "-partials"],
    }
  end

  -- Dynamic chrome from resdat leaves.
  local chromeArchives = {
    [HgssArchives.resolve(SummarySources.archives.ui.symbol, versionId).narcId] = "summary",
    [HgssArchives.resolve(SummarySources.archives.shared.symbol, versionId).narcId] = "shared",
  }
  local chromeRoleLabels = {
    primaryCursor = "primary cursor",
    performance = "performance",
    leaves = "leaves",
    ribbonControls = "ribbon controls",
    statusIcons = "status icons",
    pokerusInfected = "pokerus",
    shinyCured = "shiny markers",
  }
  local chromeDependencies = {}
  local animations = {}
  for _, roleKey in ipairs({
    "primaryCursor",
    "performance",
    "leaves",
    "ribbonControls",
    "statusIcons",
    "pokerusInfected",
    "shinyCured",
  }) do
    local result = resultOf("summary.chrome-" .. roleKey)
    local roleLabel = chromeRoleLabels[roleKey]
    for _, kind in ipairs({ "character", "palette", "cell", "animation" }) do
      local record = result[kind]
      local label = assert(chromeArchives[record.narcId], "chrome resource lives outside supported archives")
      local oracleKind = kind == "character" and "char" or kind
      chromeDependencies[#chromeDependencies + 1] = {
        name = label .. ":member:" .. record.fileId,
        role = roleLabel .. "-" .. oracleKind,
        sha1 = record.sha1,
      }
    end
    local inventory = SummarySources.chromeResources[roleKey]
    local nameBySequence = {}
    for name, selection in pairs(inventory.sequences) do
      nameBySequence[type(selection) == "number" and selection or selection.sequence] = name
    end
    for _, sequence in ipairs(result.sequences) do
      local name = assert(nameBySequence[sequence.sequenceId], "chrome sequence has no semantic name")
      assert(animations[name] == nil, "chrome inventory carries a duplicate animation")
      local playback = assert(SummarySources.chromePlaybacks[sequence.playMode], "chrome play mode unsupported")
      if #sequence.frames == 1 then
        playback = "static"
      end
      assert(
        sequence.loopStartFrameIdx >= 0 and sequence.loopStartFrameIdx < #sequence.frames,
        "chrome loop origin is outside its sequence"
      )
      local frames = {}
      for frameIndex, frame in ipairs(sequence.frames) do
        assert(type(frame.duration) == "number" and frame.duration > 0, "chrome frame timing is not positive integral")
        local visualName = summaryKebab(name) .. "-" .. (frameIndex - 1)
        assert(visuals[visualName] == nil, "chrome reuses a frame visual name")
        local visual = { image = frame.path, width = frame.width, height = frame.height }
        if frame.originX ~= 0 or frame.originY ~= 0 then
          visual.offset = { x = frame.originX, y = frame.originY }
        end
        visuals[visualName] = visual
        frames[frameIndex] = { visual = visualName, durationTicks = frame.duration }
      end
      animations[name] = { frames = frames, loopFrom = sequence.loopStartFrameIdx + 1, playback = playback }
    end
  end

  local function anchor(point)
    assert(type(point) == "table" and type(point.x) == "number" and type(point.y) == "number", "malformed anchor")
    return { x = point.x, y = point.y }
  end
  local geometry = SummarySources.chromeGeometry
  local primaryAnchors = {}
  for _, point in ipairs(geometry.primaryCursor.anchors) do
    primaryAnchors[#primaryAnchors + 1] = anchor(point)
  end
  local iconAnchors = {}
  for _, point in ipairs(geometry.primaryCursor.iconAnchors) do
    iconAnchors[#iconAnchors + 1] = anchor(point)
  end
  local move = geometry.moveDetail
  local leafAnchors = {}
  for _, point in ipairs(geometry.leaves.anchors) do
    leafAnchors[#leafAnchors + 1] = anchor(point)
  end
  local performanceRows = {}
  for _, row in ipairs(geometry.performance.rows) do
    local stars = {}
    for _, x in ipairs(geometry.performance.starXs) do
      stars[#stars + 1] = { x = x, y = row.y }
    end
    performanceRows[#performanceRows + 1] = {
      stat = row.stat,
      stars = stars,
      modifier = { x = geometry.performance.modifierX, y = row.modifierY },
      starBase = "starBase",
      starAbove = "starAbove",
      starBelow = "starBelow",
      starEmpty = "starEmpty",
      modifierPositive = "modifierPositive",
      modifierNegative = "modifierNegative",
    }
  end
  local ribbonGeometry = geometry.ribbons
  local sprites = {
    animations = animations,
    primaryCursor = {
      anchors = primaryAnchors,
      iconAnchors = iconAnchors,
      rootFocus = "rootFocus",
      moveRowFocus = "moveRowFocus",
      restrictedCancel = "restrictedCancel",
    },
    secondaryMoveCursor = {
      x = move.x,
      rowBaseY = move.rowBaseY,
      rowStep = move.rowStep,
      cancelY = move.cancelY,
      restrictedCancelY = move.restrictedCancelY,
      cancelAnchor = anchor(move.cancelAnchor),
      restrictedSpecialAnchor = anchor(move.restrictedSpecialAnchor),
    },
    performance = { rows = performanceRows },
    status = {
      anchor = anchor(geometry.status.anchor),
      animations = {
        paralysis = "paralysis",
        freeze = "freeze",
        sleep = "sleep",
        poison = "poison",
        burn = "burn",
        faint = "faint",
      },
    },
    pokerus = { anchor = anchor(geometry.pokerus.anchor), animation = "pokerusInfected" },
    shiny = { anchor = anchor(geometry.shiny.anchor), animation = "shiny" },
    pokerusCured = {
      anchor = anchor(geometry.pokerusCured.anchor),
      animation = "pokerusCured",
    },
    leaves = {
      anchors = leafAnchors,
      crownAnchor = anchor(geometry.leaves.crownAnchor),
      leaf = "leaf",
      crown = "crown",
    },
    ribbons = {
      origin = anchor(ribbonGeometry.origin),
      columns = ribbonGeometry.columns,
      columnStep = ribbonGeometry.columnStep,
      rowStep = ribbonGeometry.rowStep,
      cursor = "ribbonCursor",
      pagePrev = { anchor = anchor(ribbonGeometry.pagePrevAnchor), animation = "ribbonPagePrev" },
      pageNext = { anchor = anchor(ribbonGeometry.pageNextAnchor), animation = "ribbonPageNext" },
    },
  }
  local moveIconGeometry = geometry.moveIcons
  sprites.moveIcons = {
    infoSingle = anchor(moveIconGeometry.infoSingle),
    infoPair = { anchor(moveIconGeometry.infoPair[1]), anchor(moveIconGeometry.infoPair[2]) },
    moveRowX = moveIconGeometry.moveRowX,
    moveRowBaseY = moveIconGeometry.moveRowBaseY,
    moveRowStep = moveIconGeometry.moveRowStep,
    prospective = anchor(moveIconGeometry.prospective),
    category = anchor(moveIconGeometry.category),
    detailTypes = { anchor(moveIconGeometry.detailTypes[1]), anchor(moveIconGeometry.detailTypes[2]) },
  }
  local detailPanel = geometry.moveDetailPanel
  local switchVisual = "stamp" .. detailPanel.switchTab.stamp
  assert(
    visuals[switchVisual] ~= nil and visuals[switchVisual .. "Pressed"] ~= nil,
    "the Switch tab names an unpublished stamp"
  )
  sprites.moveDetail = {
    monIcon = { x = detailPanel.monIcon.x, y = detailPanel.monIcon.y },
    switchTab = {
      visual = switchVisual,
      pressedVisual = switchVisual .. "Pressed",
      origin = { x = detailPanel.switchTab.origin.x, y = detailPanel.switchTab.origin.y },
    },
  }

  local function frameVisual(frame)
    local visual = { image = frame.path, width = frame.width, height = frame.height }
    if frame.originX ~= 0 or frame.originY ~= 0 then
      visual.offset = { x = frame.originX, y = frame.originY }
    end
    return visual
  end
  local ballIcons = { icons = {} }
  local ballFacts = SummarySources.ballIcons
  for ballId = 1, #ballFacts.paletteSlots do
    local itemKey = summaryBallItemKey(ballId)
    local frame = assert(resultOf("summary.ball-" .. itemKey).frames[1], "ball icon carries no frame")
    local name = "ballIcon_" .. itemKey
    visuals[name] = frameVisual(frame)
    ballIcons.icons[itemKey] = name
  end
  ballIcons.center = { x = ballFacts.center.x, y = ballFacts.center.y }
  sprites.ballIcons = ballIcons

  local markings = SummarySources.markings
  local markingIcons = {}
  for index in ipairs(markings.charMembers) do
    local center = markings.centers[index]
    local unsetName = "marking" .. index .. "Unset"
    local setName = "marking" .. index .. "Set"
    visuals[unsetName] =
      frameVisual(assert(resultOf("summary.marking-" .. index .. "-unset").frames[1], "marking carries no frame"))
    visuals[setName] =
      frameVisual(assert(resultOf("summary.marking-" .. index .. "-set").frames[1], "marking carries no frame"))
    markingIcons[index] = {
      center = { x = center.x, y = center.y },
      unset = unsetName,
      set = setName,
    }
  end
  sprites.markings = markingIcons

  -- Texts.
  local function bankTokenStreams(bankId)
    local streams = {}
    local count = 0
    for _, entry in ipairs(resultOf("summary.messages-" .. bankId).entries) do
      streams[entry.id + 1] = summaryTokenize(entry.tokens)
      count = math.max(count, entry.id + 1)
    end
    assert(#streams == count, "summary message bank ids are not contiguous")
    return streams
  end

  local function compileSummaryText()
    local tokens = bankTokenStreams(SummarySources.textBanks.summary)
    assert(SummarySources.summaryNames[#tokens + 1] == nil, "summary bank carries an unexpected census")
    local labels, templates = {}, {}
    for index, stream in ipairs(tokens) do
      local name = SummarySources.summaryNames[index]
      local record = summaryLowerMessage(stream, SummarySources.textBanks.summary, index - 1)
      if record == nil or summaryIsBlankRecord(record) then
        assert(name == nil, "named summary message carries no text")
      elseif name == nil then
        error("summary bank carries an unnamed text message")
      elseif record.label ~= nil then
        labels[name] = record.label
      elseif record.template ~= nil then
        templates[name] = record.template
      end
    end
    return { labels = labels, templates = templates, count = #tokens }
  end

  local function displayText(stream, bankId, index, what)
    local record = summaryLowerMessage(stream, bankId, index)
    return summaryJoinDisplayText(record, what)
  end

  local function compileRibbonText()
    local bankId = SummarySources.textBanks.ribbons
    local tokens = bankTokenStreams(bankId)
    local labels = {}
    for _, entry in ipairs(SummarySources.ribbons) do
      labels["ribbonName_" .. entry.key] = displayText(tokens[entry.name + 1], bankId, entry.name, "the ribbon name")
      if entry.description ~= nil then
        labels["ribbonDescription_" .. entry.key] =
          displayText(tokens[entry.description + 1], bankId, entry.description, "the ribbon description")
      else
        labels["ribbonDescription_" .. entry.key] = displayText(
          tokens[SummarySources.ribbonSpecials.base + 1],
          bankId,
          SummarySources.ribbonSpecials.base,
          "the ribbon special base"
        )
      end
    end
    return labels
  end

  local function compileMonthText()
    local bankId = SummarySources.textBanks.months
    local tokens = bankTokenStreams(bankId)
    assert(#tokens == 12, "month bank carries an unexpected census")
    local months = {}
    for index, stream in ipairs(tokens) do
      months[index] = displayText(stream, bankId, index - 1, "the month bank")
    end
    return months
  end

  local function compileLandmarkText()
    local landmarkGroups = {
      { bank = SummarySources.textBanks.landmarks, prefix = "landmarkNormal" },
      { bank = SummarySources.textBanks.giftLandmarks, prefix = "landmarkGift" },
      { bank = SummarySources.textBanks.externalLandmarks, prefix = "landmarkExternal" },
    }
    local landmarks = {}
    for _, group in ipairs(landmarkGroups) do
      local tokens = bankTokenStreams(group.bank)
      local names, list = {}, {}
      for index, stream in ipairs(tokens) do
        local name = group.prefix .. "_" .. (index - 1)
        names[#names + 1] = name
        list[#list + 1] = displayText(stream, group.bank, index - 1, "landmark bank")
      end
      landmarks[group.prefix] = { names = names, list = list }
    end
    return landmarks
  end

  local summaryText = compileSummaryText()
  local ribbonLabels = compileRibbonText()
  local months = compileMonthText()
  local landmarks = compileLandmarkText()

  local labels = {}
  for name, value in pairs(summaryText.labels) do
    labels[name] = value
  end
  labels.moveNone = displayText(
    bankTokenStreams(SummarySources.textBanks.moveNames)[1],
    SummarySources.textBanks.moveNames,
    0,
    "the move-name MOVE_NONE label"
  )
  for name, value in pairs(ribbonLabels) do
    labels[name] = value
  end
  for index, value in ipairs(months) do
    labels["month" .. string.format("%02d", index)] = value
  end
  for _, groupName in ipairs({ "landmarkNormal", "landmarkGift", "landmarkExternal" }) do
    local records = landmarks[groupName]
    for position, value in ipairs(records.list) do
      labels[records.names[position]] = value
    end
  end

  visuals.levelPrefix = visualOf("summary.level-prefix")
  local text = { labels = labels, templates = summaryText.templates, roles = textRoles }

  -- Pictures: tracks plus representative portraits from the layout.
  local portraitEntries = {}
  for _, pageCombos in ipairs(layout.portraitPageCombos or {}) do
    for _, combo in ipairs(pageCombos) do
      for _, selector in ipairs(combo.selectors or {}) do
        portraitEntries[selector] = true
      end
    end
  end
  local function representativePortrait(speciesKey)
    if portraitEntries[speciesKey .. "/f0/male/plain"] then
      return speciesKey .. "/f0/male/plain"
    end
    if portraitEntries[speciesKey .. "/f0/female/plain"] then
      return speciesKey .. "/f0/female/plain"
    end
    local fallback
    for selector in pairs(portraitEntries) do
      if selector:sub(1, #speciesKey + 1) == speciesKey .. "/" then
        if fallback == nil or selector < fallback then
          fallback = selector
        end
      end
    end
    assert(fallback ~= nil, "the portrait manifest carries no portrait for " .. speciesKey)
    return fallback
  end

  local pictureResult = resultOf("summary.pictures")
  local tracksByKey = {}
  for _, track in ipairs(pictureResult.tracks) do
    tracksByKey[track.key] = track
  end
  local programSha1ById = {}
  for _, entry in ipairs(pictureResult.programSha1s) do
    programSha1ById[entry.programId] = entry.sha1
  end

  local selections = {}
  for _, species in ipairs(catalog.species) do
    if species.key ~= "EGG" and species.key ~= "BAD_EGG" and species.key ~= "NONE" then
      selections[#selections + 1] = { key = species.key, speciesId = species.nativeId }
    end
  end
  selections[#selections + 1] = { key = "EGG", egg = true, form = 0 }
  selections[#selections + 1] = { key = "EGG/f1", egg = true, form = 1 }
  table.sort(selections, function(left, right)
    return left.key < right.key
  end)

  local usedPrograms = {}
  local usedProgramSet = {}
  local pictures = {}
  local pictureDependencies = {
    { name = "picture metadata:member:0", sha1 = pictureResult.metadataSha1 },
  }
  local eggDependencies = {}
  for _, selection in ipairs(selections) do
    local track = assert(tracksByKey[selection.key], "picture closure drops its selection")
    if not usedProgramSet[track.programId] then
      usedProgramSet[track.programId] = true
      usedPrograms[#usedPrograms + 1] = track.programId
      pictureDependencies[#pictureDependencies + 1] = {
        name = "motion programs:member:" .. track.programId,
        sha1 = assert(programSha1ById[track.programId], "picture program hash is missing"),
      }
    end
    local record
    if selection.egg == true then
      eggDependencies[#eggDependencies + 1] = {
        name = "egg:front:" .. selection.form,
        role = "egg art",
      }
      record = {
        visual = SUMMARY_ASSET_DIR .. "/egg-f" .. selection.form .. ".g4im",
        cryDelayTicks = track.cryDelayTicks,
        samples = track.samples,
        placement = track.placement,
      }
    else
      record = {
        portrait = representativePortrait(selection.key),
        cryDelayTicks = track.cryDelayTicks,
        samples = track.samples,
        placement = track.placement,
      }
    end
    if track.terminal then
      record.terminal = {}
    else
      record.loopFrom = track.loopFrom
    end
    assert(record.terminal ~= nil or record.loopFrom ~= nil, "picture track ends nowhere")
    pictures[selection.key] = record
  end
  table.sort(usedPrograms)

  -- Ribbons.
  local ribbonVisualByKey = {}
  for _, entry in ipairs(SummarySources.ribbons) do
    ribbonVisualByKey[entry.key] = visuals["ribbonArt_" .. entry.key]
  end
  local ribbonEntries = {}
  for index, entry in ipairs(SummarySources.ribbons) do
    local visual = assert(ribbonVisualByKey[entry.key], "ribbon art is missing")
    local record = {
      key = entry.key,
      bitGroup = entry.bitGroup,
      bit = entry.bit,
      name = "ribbonName_" .. entry.key,
      description = "ribbonDescription_" .. entry.key,
      art = { image = visual.image, width = visual.width, height = visual.height, palette = entry.palette },
    }
    if entry.special ~= nil then
      assert(
        type(entry.special) == "number" and entry.special >= 0 and entry.special <= 13,
        "special ribbon slot is outside the context array"
      )
      record.special = entry.special + 1
    end
    ribbonEntries[index] = record
  end
  local baseDescription
  for _, entry in ipairs(SummarySources.ribbons) do
    if entry.special ~= nil then
      baseDescription = ribbonLabels["ribbonDescription_" .. entry.key]
      break
    end
  end
  assert(baseDescription ~= nil, "the ribbon table carries a special ribbon")
  local initialSpecials = {}
  for _ = 1, 14 do
    initialSpecials[#initialSpecials + 1] = baseDescription
  end
  local ribbons = {
    entries = ribbonEntries,
    initialSpecialDescriptions = initialSpecials,
    descriptionChoices = { base = SummarySources.ribbonSpecials.base, slots = SummarySources.ribbonSpecials.slots },
  }

  -- Performance + dex from fact values over the adopted catalog.
  local performanceForms = {}
  local performanceNames = {}
  local performanceDependencies = {}
  -- Dependency order is catalog order (ascending native id, forms
  -- ascending): the bundle digest must not depend on process-local
  -- pairs() iteration order, so iterate the sorted catalog directly.
  local orderedSpecies = {}
  for _, species in ipairs(catalog.species) do
    if species.key ~= "EGG" and species.key ~= "BAD_EGG" and species.key ~= "NONE" then
      orderedSpecies[#orderedSpecies + 1] = species
    end
  end
  table.sort(orderedSpecies, function(left, right)
    if left.nativeId ~= right.nativeId then
      return left.nativeId < right.nativeId
    end
    return left.key < right.key
  end)
  for _, species in ipairs(orderedSpecies) do
    local speciesKey = species.key
    do
      local speciesId = species.nativeId
      local baseMember = SummarySources.performanceArcIdxs[speciesId + 1]
      assert(baseMember ~= nil, "performance covers no species")
      local formIds = {}
      for _, formId in ipairs(species.formIds) do
        formIds[#formIds + 1] = formId
      end
      table.sort(formIds)
      for _, formId in ipairs(formIds) do
        local memberId = baseMember + formId
        local fact = assert(performanceFacts["member-" .. memberId], "performance fact is missing")
        performanceDependencies[#performanceDependencies + 1] = {
          name = "performance:member:" .. memberId,
          role = "performance " .. speciesKey,
          sha1 = fact.sha1,
        }
        local bytes = summaryFactBytes(fact)
        assert(#bytes == 20, "performance record has an unexpected size")
        local values = { string.byte(bytes, 1, 20) }
        local named = {
          power = values[1],
          stamina = values[2],
          jump = values[3],
          skill = values[4],
          speed = values[5],
        }
        local bounds = {
          power = { lo = values[10], hi = values[11] },
          stamina = { lo = values[12], hi = values[13] },
          jump = { lo = values[14], hi = values[15] },
          skill = { lo = values[16], hi = values[17] },
          speed = { lo = values[18], hi = values[19] },
        }
        local rows = {}
        for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
          local bound = bounds[stat]
          assert(bound.lo <= named[stat] and named[stat] <= bound.hi, "performance record breaks its bounds")
          rows[stat] = { base = named[stat], lo = bound.lo, hi = bound.hi }
        end
        local key = speciesKey .. "/f" .. formId
        performanceForms[key] = rows
        performanceNames[#performanceNames + 1] = key
      end
    end
  end
  table.sort(performanceNames)
  local orderedForms = {}
  for _, key in ipairs(performanceNames) do
    orderedForms[key] = performanceForms[key]
  end
  local modifiers = {}
  for _, row in ipairs(SummarySources.performanceNatureMods) do
    modifiers[#modifiers + 1] = { power = row[1], skill = row[2], speed = row[3], jump = row[4], stamina = row[5] }
  end
  local performance = {
    forms = orderedForms,
    natureModifiers = modifiers,
    zeroAprijuice = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
  }

  local dexBytes = summaryFactBytes(dexFact)
  assert(#dexBytes == 494 * 2, "dex order has an unexpected size")
  local regional = {}
  for species = 0, 493 do
    regional[species] = string.byte(dexBytes, species * 2 + 1) + string.byte(dexBytes, species * 2 + 2) * 256
  end
  local dexNumbers = {}
  for _, species in ipairs(catalog.species) do
    if species.key ~= "EGG" and species.key ~= "BAD_EGG" and species.key ~= "NONE" then
      assert(species.nativeId >= 1 and species.nativeId <= 493, "dex mapping covers no species")
      dexNumbers[species.key] = { national = species.nativeId, regional = regional[species.nativeId] or 0 }
    end
  end

  -- Memo.
  local MEMO_BINDING_KINDS = {
    metYear = "number",
    metMonth = "month",
    metDay = "number",
    metLevel = "number",
    metLocation = "landmark",
    eggYear = "number",
    eggMonth = "month",
    eggDay = "number",
    eggLocation = "landmark",
    migrationRegion = "landmark",
  }
  local function normalizeMemoTemplate(_, msgId, template)
    local normalized = {}
    for _, segment in ipairs(template.segments) do
      if segment.kind == "text" then
        normalized[#normalized + 1] = { kind = "text", value = segment.value }
      elseif segment.kind == "lineBreak" then
        if segment.flow == nil then
          normalized[#normalized + 1] = { kind = "lineBreak" }
        else
          normalized[#normalized + 1] = { kind = "lineBreak", flow = segment.flow }
        end
      elseif segment.kind == "color" then
        normalized[#normalized + 1] = { kind = "color", color = segment.color }
      else
        local semantic = SummarySources.memoFieldSemantics[segment.field]
        assert(semantic ~= nil, "memo template carries an unmapped placeholder field")
        if semantic == "metLocation" and SummarySources.memoMigrationTemplates[msgId] == true then
          semantic = "migrationRegion"
        end
        assert(segment.kind == MEMO_BINDING_KINDS[semantic], "memo placeholder disagrees with its binding")
        normalized[#normalized + 1] = { kind = semantic }
      end
    end
    assert(#normalized > 0, "memo template carries no segments")
    return normalized
  end
  local function compileLandmarkMaps()
    local bases = SummarySources.memoLocationBases
    local normal = landmarks.landmarkNormal
    local gift = landmarks.landmarkGift
    local external = landmarks.landmarkExternal
    local wildByLocation = {}
    for position, name in ipairs(normal.names) do
      wildByLocation[bases.normal + position - 1] = name
    end
    local giftByLocation = {}
    for offset, name in ipairs(gift.names) do
      giftByLocation[bases.gift + offset - 1] = name
      wildByLocation[bases.gift + offset - 1] = name
    end
    for offset, name in ipairs(external.names) do
      wildByLocation[bases.external + offset - 1] = name
    end
    local fallback = external.names[3]
    assert(type(fallback) == "string" and fallback ~= "", "external bank carries no fallback")
    return { wildByLocation = wildByLocation, giftByLocation = giftByLocation, fallback = fallback }
  end
  local landmarkMaps = compileLandmarkMaps()
  local migrationRegions = {}
  for game, region in pairs(SummarySources.memoMigrationRegions) do
    local location = SummarySources.memoLocations[region]
    assert(location ~= nil, "migration inventory names an unknown region")
    local key = landmarkMaps.giftByLocation[location]
    assert(type(key) == "string" and key ~= "", "gift bank carries no migration region")
    migrationRegions[game] = key
  end
  local memoConditions = {}
  for _, source in ipairs(SummarySources.memoConditions) do
    local name = SummarySources.summaryNames[source.template + 1]
    assert(name ~= nil, "memo condition selects no named template")
    local lowered = summaryText.templates[name]
    assert(lowered ~= nil, "memo condition template lowers to no template record")
    local match = { isEgg = source.egg, fateful = source.fateful }
    if source.mine ~= nil then
      match.mine = source.mine
    end
    if source.eggLocation ~= nil then
      match.eggLocation = source.eggLocation
    end
    if source.metLocation ~= nil then
      match.metLocation = source.metLocation
    end
    memoConditions[#memoConditions + 1] = {
      key = source.key,
      selectable = source.closure ~= true,
      match = match,
      lines = {
        nature = source.nature,
        date = source.date,
        characteristic = source.characteristic,
        flavor = source.flavor,
        eggWatch = source.eggWatch,
      },
      dateTemplate = { segments = normalizeMemoTemplate(source.key, source.template, lowered) },
    }
  end
  local statNames = { "Hp", "Attack", "Defense", "Speed", "SpAttack", "SpDefense" }
  local characteristics = {}
  for stat = 1, 6 do
    characteristics[stat] = {}
    for mod = 0, 4 do
      characteristics[stat][mod + 1] = "characteristic" .. statNames[stat] .. mod
    end
  end
  local monthNames = {}
  for index in ipairs(months) do
    monthNames[index] = "month" .. string.format("%02d", index)
  end
  local giftEggOrigins = {}
  for _, origin in ipairs(SummarySources.memoGiftEggOrigins) do
    giftEggOrigins[#giftEggOrigins + 1] = origin
  end
  local memo = {
    conditions = memoConditions,
    locations = {
      palPark = SummarySources.memoLocations.palPark,
      linkTrade = SummarySources.memoLocations.linkTrade,
      linkTrade2 = SummarySources.memoLocations.linkTrade2,
      ranger = SummarySources.memoLocations.ranger,
      giftEggOrigins = giftEggOrigins,
    },
    months = monthNames,
    landmarks = landmarkMaps,
    migrationRegions = migrationRegions,
    characteristics = characteristics,
    flavors = {
      default = "characteristicBase",
      byFlavor = { "flavorSpicy", "flavorDry", "flavorSweet", "flavorBitter", "flavorSour" },
    },
    eggWatch = {
      thresholds = SummarySources.memoEggWatch.thresholds,
      templates = { "eggWatchSoon", "eggWatchClose", "eggWatchDistant", "eggWatchFar" },
    },
  }

  local touch = {}
  for _, entry in ipairs(SummarySources.touch) do
    assert(type(entry.key) == "string" and entry.key ~= "", "touch entry unnamed")
    assert(touch[entry.key] == nil, "touch entry duplicated")
    touch[entry.key] = { top = entry.top, bottom = entry.bottom, left = entry.left, right = entry.right }
  end

  local transitions = {}
  for _, name in ipairs({ "moveDetail", "ribbonDetail" }) do
    local source = SummarySources.transitions[name]
    transitions[name] = { pane = source.pane, axis = source.axis, positions = source.positions }
  end

  local manifest = {
    schema = SummaryAssetSchema.SCHEMA,
    paneSize = { width = SummaryAssetSchema.PANE_WIDTH, height = SummaryAssetSchema.PANE_HEIGHT },
    groups = groups,
    windows = windows,
    visuals = visuals,
    sprites = sprites,
    hitboxes = { touch = touch },
    text = text,
    palettes = palettes,
    bars = bars,
    pictures = pictures,
    ribbons = ribbons,
    performance = performance,
    dexNumbers = dexNumbers,
    memo = memo,
    sounds = {},
    transitions = transitions,
  }
  local ok, err = pcall(SummaryCache.validateManifest, manifest)
  assert(ok, "compiled summary manifest is invalid: " .. tostring(err))

  local dependencies = {
    { name = "assetContract", sha1 = SummaryCache.FORMAT .. ":" .. SummaryCache.SCHEMA },
  }
  local function addFactsSegment(segment)
    for index, read in ipairs(staticReads) do
      if read.segment == segment then
        dependencies[#dependencies + 1] = {
          name = read.label .. ":member:" .. read.memberId,
          role = read.role,
          sha1 = staticFacts[index].sha1,
        }
      end
    end
  end
  addFactsSegment("a")
  addFactsSegment("b")
  for _, dependency in ipairs(chromeDependencies) do
    dependencies[#dependencies + 1] = dependency
  end
  addFactsSegment("c")
  for _, dependency in ipairs(pictureDependencies) do
    dependencies[#dependencies + 1] = dependency
  end
  for _, dependency in ipairs(eggDependencies) do
    dependencies[#dependencies + 1] = dependency
  end
  for _, dependency in ipairs(performanceDependencies) do
    dependencies[#dependencies + 1] = dependency
  end
  dependencies[#dependencies + 1] = { name = "dexOrder:member:0", role = "dex order", sha1 = dexFact.sha1 }

  local dependencyRecord = {
    cacheFormat = SummaryCache.FORMAT,
    schema = SummaryCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = SummarySources.provenance,
    selection = SummarySources,
    dependencies = dependencies,
    closure = { programs = usedPrograms },
  }
  local marker = SummaryCache.marker(romSha1, Hashing.hashLua(dependencyRecord))
  return {
    records = {
      { role = "manifest", kind = "lua", value = monLiteral(manifest) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = monLiteral(dependencyRecord) },
    },
    references = sortedReferences(SummaryCache.referencedPaths(manifest)),
  }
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

local function validateSummary(cacheFs)
  return auditReady(cacheFs, "summary", SummaryCache.markerPath(), SummaryCache.isReady)
end

local function validateMonCatalog(cacheFs)
  return auditReady(cacheFs, "mon-catalog", MonCache.catalogMarkerPath(), MonCache.isCatalogReady)
end

local function validateMonLayout(cacheFs)
  return auditSimple(cacheFs, "mon-layout", function()
    local marker = cacheFs:read(MonCache.layoutMarkerPath())
    if type(marker) ~= "string" or marker == "" then
      return false, "mon-layout audit: marker is missing"
    end
    if not MonCache.isLayoutReady(cacheFs, marker) then
      return false, "mon-layout audit: layout manifests are not ready"
    end
    -- Cross-check against the public summary index when it is published:
    -- page counts must agree with both layout manifests.
    local indexOk, index = pcall(MonCache.loadIndex, cacheFs)
    if indexOk and type(index) == "table" then
      local icons = cacheFs:loadLua(MonCache.iconManifestPath())
      local portraits = cacheFs:loadLua(MonCache.portraitManifestPath())
      if
        type(icons) == "table"
        and type(portraits) == "table"
        and (#index.iconPages ~= #icons.pageIds or #index.portraitPages ~= #portraits.pageIds)
      then
        return false, "mon-layout audit: index and layout manifests disagree"
      end
    end
    return true
  end)
end

local function validateMonIconPage(cacheFs, selector)
  local marker = cacheFs:read(MonCache.pageMarkerPath("icons", selector.pageId))
  if type(marker) ~= "string" or marker == "" then
    return false, "mon-icon-page audit: marker is missing"
  end
  return auditSimple(cacheFs, "mon-icon-page", function()
    return MonCache.isPageReady(cacheFs, "icons", selector.pageId, marker) == true
  end)
end

local function validateMonPortraitPage(cacheFs, selector)
  local marker = cacheFs:read(MonCache.pageMarkerPath("portraits", selector.pageId))
  if type(marker) ~= "string" or marker == "" then
    return false, "mon-portrait-page audit: marker is missing"
  end
  return auditSimple(cacheFs, "mon-portrait-page", function()
    return MonCache.isPageReady(cacheFs, "portraits", selector.pageId, marker) == true
  end)
end

local function validateMonSummary(cacheFs)
  return auditReady(cacheFs, "mon-summary", MonCache.markerPath(), MonCache.isReady)
end

Mons.validators = {
  summary = validateSummary,
  ["mon-catalog"] = validateMonCatalog,
  ["mon-layout"] = validateMonLayout,
  ["mon-icon-page"] = validateMonIconPage,
  ["mon-portrait-page"] = validateMonPortraitPage,
  ["mon-summary"] = validateMonSummary,
}

return Mons
