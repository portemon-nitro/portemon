-- Berry Pots recipe: Lua-owned composition over generic operations.
-- Leaf jobs render both panes (clipped to the visible band), the
-- common and per-berry plant clips, the list-menu tile strip cells,
-- the ink palettes and bank-248 messages, and project the growth
-- records; buildBerryPotsFinalize assembles the manifest, provenance
-- and marker emitted by the emit.bundle root.

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BerryPotsSources = require("romdump.src.config.BerryPotsSources")
local ItemSources = require("romdump.src.config.ItemSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local SCREEN_ROLES = {
  top = { stem = "background-top", palette = "topPalette", character = "topCharacter", screen = "topScreen" },
  bottom = {
    stem = "background-bottom",
    palette = "bottomPalette",
    character = "bottomCharacter",
    screen = "bottomScreen",
  },
}

local function berryPotsFamilies(version)
  local archive = HgssArchives.resolve(BerryPotsSources.archive.alias, version.id)
  local members = BerryPotsSources.archive.members
  local assetDir = BerryPotsCache.assetDir()
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end
  local visibleHeight = BerryPotsSources.archive.visibleHeight
  for _, role in ipairs({ "top", "bottom" }) do
    local selection = SCREEN_ROLES[role]
    add({
      name = "berry-pots.screen-" .. role,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(members[selection.character]),
        palette = member(members[selection.palette]),
        screen = member(members[selection.screen]),
      },
      parameters = {
        transparentZero = true,
        backdrop = false,
        region = { x = 0, y = 0, widthTiles = 32, heightTiles = visibleHeight / 8 },
      },
      outputs = { image = { kind = "file", path = assetDir .. "/" .. selection.stem .. ".g4im" } },
      size = "normal",
    })
  end
  local function spriteClip(name, sources, sequenceId, stem)
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = sources,
      parameters = { sequenceId = sequenceId, mapping = 0, emptyCell = "transparent_pixel" },
      outputs = {
        frames = {
          kind = "id",
          directory = assetDir .. "/" .. stem .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  for _, clip in ipairs(BerryPotsSources.commonSequences) do
    spriteClip("berry-pots.common-" .. clip.role, {
      character = member(members.commonCharacter),
      palette = member(members.commonPalette),
      cells = member(members.commonCells),
      animation = member(members.commonAnimation),
    }, clip.sequenceId, "common-" .. clip.role)
  end
  for ordinal = 0, BerryPotsSources.berryCount - 1 do
    for _, clip in ipairs(BerryPotsSources.plantSequences) do
      spriteClip("berry-pots.plant-" .. ordinal .. "-" .. clip.role, {
        character = member(members.firstPlantCharacter + ordinal),
        palette = member(members.firstPlantPalette + ordinal),
        cells = member(members.plantCells),
        animation = member(members.plantAnimation),
      }, clip.sequenceId, "plant-" .. ordinal .. "-" .. clip.role)
    end
  end
  local listMenu = BerryPotsSources.listMenu
  local listPath = HgssArchives.resolve(listMenu.archive.alias, version.id).path
  for tileId = listMenu.firstTile, listMenu.lastTile do
    add({
      name = "berry-pots.list-tile-" .. tileId,
      operation = "nitro.g2d.tiles",
      sources = {
        character = martNarcMember(listPath, listMenu.charMember),
        palette = martNarcMember(listPath, listMenu.paletteMember),
      },
      parameters = {
        widthTiles = 1,
        heightTiles = 1,
        entries = { { sourceIndex = tileId, destX = 0, destY = 0, bank = 0 } },
      },
      outputs = { image = { kind = "file", path = assetDir .. "/list-tile-" .. tileId .. ".g4im" } },
      size = "normal",
    })
  end
  local function paletteLeaf(name, palettePath, memberId, bank, count)
    local indices = {}
    for index = 0, count - 1 do
      indices[#indices + 1] = index
    end
    add({
      name = name,
      operation = "nitro.g2d.palette",
      sources = { palette = martNarcMember(palettePath, memberId) },
      parameters = { banks = { bank }, entries = indices },
      outputs = {},
      size = "normal",
    })
  end
  local fontPalette = BerryPotsSources.fontPalette
  paletteLeaf(
    "berry-pots.palette-font",
    HgssArchives.resolve(fontPalette.archive.alias, version.id).path,
    fontPalette.memberId,
    0,
    fontPalette.count
  )
  local closeInk = BerryPotsSources.textInk.close
  paletteLeaf("berry-pots.palette-lower", archive.path, closeInk.memberId, closeInk.bank, 16)
  paletteLeaf("berry-pots.palette-sbox", listPath, listMenu.paletteMember, 0, 16)
  local messageIds = {}
  for index = 1, #BerryPotsSources.messages.roles do
    messageIds[index] = index - 1
  end
  add({
    name = "berry-pots.messages",
    operation = "hgss.message_entries",
    sources = {
      archive = martNarcMember(
        HgssArchives.resolve(BerryPotsSources.messages.archive.alias, version.id).path,
        BerryPotsSources.messages.bank
      ),
    },
    parameters = {
      messageIds = messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  local growthSource = BerryPotsSources.growth
  local growthPath = HgssArchives.resolve(growthSource.alias, version.id).path
  local growthFacts = {}
  for ordinal = 0, growthSource.memberCount - 1 do
    growthFacts[#growthFacts + 1] = {
      role = "growth-" .. ordinal,
      source = { kind = "narc_member", path = growthPath, memberId = ordinal, lz10 = "auto" },
      values = true,
    }
  end
  add({
    name = "berry-pots.growth",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = growthFacts, maxValueBytes = 4096 },
    outputs = {},
    size = "normal",
  })
  add({
    name = "berry-pots",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = BerryPotsCache.manifestPath() },
      provenance = { kind = "file", path = BerryPotsCache.provenancePath() },
      marker = { kind = "file", path = BerryPotsCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local PLAYBACK_BY_MODE = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

local function buildBerryPotsFinalize(results, romSha1, versionId)
  local Hashing = require("romdump.src.build.Hashing")
  local directory = BerryPotsCache.assetDir()
  local function result(name)
    return assert(results[name], "berry-pots finalize needs adopted results for " .. name)
  end
  local function screenRecord(leafName, stem)
    local metadata = result(leafName)
    local expectedPath = directory .. "/" .. stem .. ".g4im"
    assert(metadata.path == expectedPath, "berry-pots screen path does not match its binding: " .. leafName)
    return { image = expectedPath, width = metadata.width, height = metadata.height, offsetX = 0, offsetY = 0 }
  end
  local function clipRecord(leafName, _)
    local metadata = result(leafName)
    local playback = PLAYBACK_BY_MODE[metadata.playMode]
    assert(playback ~= nil, "berry-pots clip carries an unsupported source play mode")
    assert(metadata.playMode ~= "reverse_loop", "berry-pots clip carries an unsupported reverse-loop play mode")
    local reverse = metadata.playMode == "reverse"
    local frames, totalTicks = {}, 0
    local first, last, step = 1, #metadata.frames, 1
    if reverse then
      first, last, step = #metadata.frames, 1, -1
    end
    for position = first, last, step do
      local frame = metadata.frames[position]
      frames[#frames + 1] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.originX,
        offsetY = frame.originY,
        ticks = frame.duration,
      }
      totalTicks = totalTicks + frame.duration
    end
    if #frames == 1 then
      playback = "static"
    end
    local loopFrom = reverse and (#frames - metadata.loopStartFrameIdx) or (metadata.loopStartFrameIdx + 1)
    return { playback = playback, loopFrom = loopFrom, totalTicks = totalTicks, frames = frames }
  end
  local backgrounds = {}
  for _, role in ipairs({ "top", "bottom" }) do
    backgrounds[role] = screenRecord("berry-pots.screen-" .. role, SCREEN_ROLES[role].stem)
  end
  local common = {}
  for _, clip in ipairs(BerryPotsSources.commonSequences) do
    common[clip.role] = clipRecord("berry-pots.common-" .. clip.role, "common-" .. clip.role)
  end
  local growthSource = BerryPotsSources.growth
  local growthFactsByRole = {}
  for _, fact in ipairs(result("berry-pots.growth").facts) do
    growthFactsByRole[fact.role] = fact
  end
  local function plainGrowthBytes(values)
    if #values == growthSource.recordBytes then
      return values
    end
    local marker = values[1]
    if marker == 0x10 or marker == 0x11 then
      local parts = {}
      for valueIndex, value in ipairs(values) do
        parts[valueIndex] = string.char(value)
      end
      local bytes = table.concat(parts)
      local Lz = require(marker == 0x10 and "libs.codec.src.Lz10" or "libs.codec.src.Lz11")
      local plain = assert(Lz.decode(bytes))
      local out = {}
      for index = 1, #plain do
        out[index] = string.byte(plain, index)
      end
      return out
    end
    return values
  end
  local growth = {}
  local growthDependencies = {}
  for ordinal = 0, growthSource.memberCount - 1 do
    local fact = assert(growthFactsByRole["growth-" .. ordinal], "growth fact is absent: " .. ordinal)
    growthDependencies[#growthDependencies + 1] = {
      name = "berry-pots-growth:member:" .. ordinal,
      role = "growth",
      sha1 = fact.sha1,
    }
    local member = plainGrowthBytes(fact.values)
    assert(#member == growthSource.recordBytes, "growth record is not twelve bytes")
    local multiplier = member[growthSource.multiplierOffset + 1]
    local hours = member[growthSource.hoursOffset + 1]
    local drain = member[growthSource.drainOffset + 1]
    assert(multiplier ~= nil and hours ~= nil and drain ~= nil, "growth record carries a non-positive field")
    local key =
      assert(ItemSources.itemKeys[growthSource.firstBerryItemId + ordinal], "growth member resolves no berry item key")
    assert(growth[key] == nil, "growth member resolves a duplicate berry item key")
    growth[key] = { intervalMinutes = hours * 60, drainPerHour = drain, yieldMultiplier = multiplier }
  end
  local plants = {}
  for ordinal = 0, BerryPotsSources.berryCount - 1 do
    local key = assert(ItemSources.itemKeys[growthSource.firstBerryItemId + ordinal])
    local entry = {}
    for _, clip in ipairs(BerryPotsSources.plantSequences) do
      entry[clip.role] =
        clipRecord("berry-pots.plant-" .. ordinal .. "-" .. clip.role, "plant-" .. ordinal .. "-" .. clip.role)
    end
    plants[key] = entry
  end
  local tiles = {}
  for tileId = BerryPotsSources.listMenu.firstTile, BerryPotsSources.listMenu.lastTile do
    local metadata = result("berry-pots.list-tile-" .. tileId)
    local expectedPath = directory .. "/list-tile-" .. tileId .. ".g4im"
    assert(metadata.path == expectedPath, "berry-pots list tile path does not match its binding")
    tiles[#tiles + 1] =
      { image = expectedPath, width = metadata.width, height = metadata.height, offsetX = 0, offsetY = 0 }
  end
  local messagesById = {}
  for _, entry in ipairs(result("berry-pots.messages").entries) do
    messagesById[entry.id] = martTokenize(entry.tokens)
  end
  local messages = {}
  for position, role in ipairs(BerryPotsSources.messages.roles) do
    messages[role] = assert(messagesById[position - 1], "berry-pots message is missing: " .. role)
  end
  local function paletteColors(leafName, expectedBank, count)
    local entries = assert(result(leafName).entries, "berry-pots palette entries are missing")
    assert(#entries == count, "berry-pots palette entry count disagrees with its declaration")
    local colors = {}
    for position, entry in ipairs(entries) do
      assert(
        entry.bank == expectedBank and entry.index == expectedBank * 16 + position - 1,
        "berry-pots palette entries keep bank order"
      )
      colors[position - 1] = { r = entry.r, g = entry.g, b = entry.b }
    end
    return colors
  end
  local function inkTriple(colors, selection, role)
    return {
      foreground = assert(colors[selection.foreground], role .. " ink carries its foreground entry"),
      shadow = assert(colors[selection.shadow], role .. " ink carries its shadow entry"),
      background = assert(colors[selection.background], role .. " ink carries its background entry"),
    }
  end
  local fontColors = paletteColors("berry-pots.palette-font", 0, BerryPotsSources.fontPalette.count)
  local closeInk = BerryPotsSources.textInk.close
  local lowerColors = paletteColors("berry-pots.palette-lower", closeInk.bank, 16)
  local sboxColors = paletteColors("berry-pots.palette-sbox", 0, 16)
  local textColors = {
    status = inkTriple(fontColors, BerryPotsSources.textInk.status, "status"),
    close = inkTriple(lowerColors, closeInk, "close"),
    listNormal = inkTriple(sboxColors, BerryPotsSources.textInk.listNormal, "list normal"),
    listSelected = inkTriple(sboxColors, BerryPotsSources.textInk.listSelected, "list selected"),
  }
  local manifest = {
    schema = BerryPotsCache.SCHEMA,
    versionId = versionId,
    backgrounds = backgrounds,
    growth = growth,
    plants = plants,
    common = common,
    messages = messages,
    listMenu = { tiles = tiles },
    textColors = textColors,
  }
  local valid, reason = BerryPotsCache.validateManifest(manifest)
  assert(valid, "compiled berry-pots manifest is invalid: " .. tostring(reason))
  local dependencies = {
    { name = "assetContract", sha1 = BerryPotsCache.FORMAT .. ":" .. BerryPotsCache.SCHEMA },
    { name = "berryPotsSources", sha1 = Hashing.hashLua(BerryPotsSources) },
  }
  for _, dependency in ipairs(growthDependencies) do
    dependencies[#dependencies + 1] = dependency
  end
  local provenance = {
    cacheFormat = BerryPotsCache.FORMAT,
    schema = BerryPotsCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(BerryPotsSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = BerryPotsCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = BerryPotsCache.referencedPaths(manifest),
  }
end

return {
  families = berryPotsFamilies,
  buildBerryPotsFinalize = buildBerryPotsFinalize,
}
