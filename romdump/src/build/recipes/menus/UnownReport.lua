-- Unown Report recipe: Lua-owned composition over generic
-- operations. Leaf jobs render both panes and their overlays, the
-- book and arrow sprite clips, the twenty-eight Unown form icons,
-- the font palette entries and bank-1 messages;
-- buildUnownReportFinalize assembles the manifest, provenance and
-- marker emitted by the emit.bundle root.

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local MonSources = require("romdump.src.config.MonSources")
local UnownReportCache = require("libs.assets.src.UnownReportCache")
local UnownReportSources = require("romdump.src.config.UnownReportSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local SCREEN_STEMS = {
  main = "main",
  mainCover = "main-cover",
  mainForms = "main-forms",
  mainInfo = "main-info",
  sub = "sub",
  subCover = "sub-cover",
  subForms = "sub-forms",
  subInfo = "sub-info",
}
local SCREEN_MEMBERS = {
  main = { character = "mainCharacter", palette = "mainPalette", screen = "mainBaseScreen" },
  mainCover = { character = "mainCharacter", palette = "mainPalette", screen = "mainCoverScreen" },
  mainForms = { character = "mainCharacter", palette = "mainPalette", screen = "mainFormsScreen" },
  mainInfo = { character = "mainCharacter", palette = "mainPalette", screen = "mainInfoScreen" },
  sub = { character = "subCharacter", palette = "subPalette", screen = "subBaseScreen" },
  subCover = { character = "subCharacter", palette = "subPalette", screen = "subCoverScreen" },
  subForms = { character = "subCharacter", palette = "subPalette", screen = "subFormsScreen" },
  subInfo = { character = "subCharacter", palette = "subPalette", screen = "subInfoScreen" },
}

local function reportIconPalette()
  local unownId = assert(MonSources.speciesId("UNOWN"), "the Unown species identity resolves")
  local base = MonSources.iconPalette(unownId, 0, false)
  for form = 1, 27 do
    assert(MonSources.iconPalette(unownId, form, false) == base, "every Unown form shares the report icon palette")
  end
  return base
end

local function unownReportFamilies(version)
  local archive = HgssArchives.resolve(UnownReportSources.archive.alias, version.id)
  local members = UnownReportSources.archive.members
  local assetDir = UnownReportCache.assetDir()
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end
  for _, role in ipairs({ "main", "mainCover", "mainForms", "mainInfo", "sub", "subCover", "subForms", "subInfo" }) do
    local selection = SCREEN_MEMBERS[role]
    add({
      name = "unown-report.screen-" .. role,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(members[selection.character]),
        palette = member(members[selection.palette]),
        screen = member(members[selection.screen]),
      },
      parameters = { transparentZero = true, backdrop = false },
      outputs = { image = { kind = "file", path = assetDir .. "/" .. SCREEN_STEMS[role] .. ".g4im" } },
      size = "normal",
    })
  end
  local function spriteClip(name, sequenceId, stem)
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(members.spriteCharacter),
        palette = member(members.spritePalette),
        cells = member(members.spriteCells),
        animation = member(members.spriteAnim),
      },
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
  for sequenceId = 0, 1 do
    spriteClip("unown-report.book-" .. sequenceId, sequenceId, "book-" .. sequenceId)
  end
  for sequenceId = 2, 4 do
    spriteClip("unown-report.prev-" .. sequenceId, sequenceId, "prev-" .. sequenceId)
  end
  for sequenceId = 5, 7 do
    spriteClip("unown-report.next-" .. sequenceId, sequenceId, "next-" .. sequenceId)
  end
  local unownId = assert(MonSources.speciesId("UNOWN"), "the Unown species identity resolves")
  local icons = UnownReportSources.icons
  local iconsPath = HgssArchives.resolve(icons.archive.alias, version.id).path
  local iconPalette = reportIconPalette()
  for form = 0, 27 do
    add({
      name = "unown-report.icon-" .. form,
      operation = "nitro.g2d.animation",
      sources = {
        character = martNarcMember(iconsPath, MonSources.iconNaix(unownId, false, form)),
        palette = martNarcMember(iconsPath, icons.paletteMember),
        cells = martNarcMember(iconsPath, icons.cellMember),
        animation = martNarcMember(iconsPath, icons.animMember),
      },
      parameters = {
        sequenceId = 0,
        mapping = 0,
        emptyCell = "transparent_pixel",
        paletteOverride = iconPalette,
      },
      outputs = {
        frames = {
          kind = "id",
          directory = assetDir .. "/icon-" .. form .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  local fontPalette = UnownReportSources.fontPalette
  local fontEntries = {}
  for index = 0, fontPalette.count - 1 do
    fontEntries[#fontEntries + 1] = index
  end
  add({
    name = "unown-report.palette-font",
    operation = "nitro.g2d.palette",
    sources = {
      palette = martNarcMember(HgssArchives.resolve(fontPalette.archive.alias, version.id).path, fontPalette.memberId),
    },
    parameters = { banks = { 0 }, entries = fontEntries },
    outputs = {},
    size = "normal",
  })
  add({
    name = "unown-report.messages",
    operation = "hgss.message_entries",
    sources = {
      archive = martNarcMember(
        HgssArchives.resolve(UnownReportSources.messages.archive.alias, version.id).path,
        UnownReportSources.messages.bank
      ),
    },
    parameters = {
      messageIds = UnownReportSources.messages.messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "unown-report",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = UnownReportCache.manifestPath() },
      provenance = { kind = "file", path = UnownReportCache.provenancePath() },
      marker = { kind = "file", path = UnownReportCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local PLAYBACK_BY_MODE = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

local function buildUnownReportFinalize(results, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  local directory = UnownReportCache.assetDir()
  local function result(name)
    return assert(results[name], "unown-report finalize needs adopted results for " .. name)
  end
  local function screenRecord(leafName, stem)
    local metadata = result(leafName)
    local expectedPath = directory .. "/" .. stem .. ".g4im"
    assert(metadata.path == expectedPath, "unown-report screen path does not match its binding: " .. leafName)
    return { image = expectedPath, width = metadata.width, height = metadata.height, offsetX = 0, offsetY = 0 }
  end
  local backgrounds = {}
  for _, role in ipairs({ "main", "mainCover", "mainForms", "mainInfo", "sub", "subCover", "subForms", "subInfo" }) do
    backgrounds[role] = screenRecord("unown-report.screen-" .. role, SCREEN_STEMS[role])
  end
  for role, pane in pairs(backgrounds) do
    assert(pane.width == 256 and pane.height >= 192, "the " .. role .. " pane must publish the native 256-wide raster")
  end
  local function clipRecord(leafName, _)
    local metadata = result(leafName)
    local playback = PLAYBACK_BY_MODE[metadata.playMode]
    assert(playback ~= nil, "unown-report clip carries an unsupported source play mode")
    assert(
      type(metadata.loopStartFrameIdx) == "number"
        and metadata.loopStartFrameIdx >= 0
        and metadata.loopStartFrameIdx < #metadata.frames,
      "unown-report clip loop origin is outside the sequence"
    )
    local reverse = metadata.playMode == "reverse" or metadata.playMode == "reverse_loop"
    assert(metadata.playMode ~= "reverse_loop", "unown-report clip carries an unsupported reverse-loop play mode")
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
  local book = {}
  for sequenceId = 0, 1 do
    book[sequenceId] = clipRecord("unown-report.book-" .. sequenceId, "book-" .. sequenceId)
  end
  local previous = {}
  for sequenceId = 2, 4 do
    previous[sequenceId] = clipRecord("unown-report.prev-" .. sequenceId, "prev-" .. sequenceId)
  end
  local nextClips = {}
  for sequenceId = 5, 7 do
    nextClips[sequenceId] = clipRecord("unown-report.next-" .. sequenceId, "next-" .. sequenceId)
  end
  local icons = {}
  for form = 0, 27 do
    local metadata = result("unown-report.icon-" .. form)
    assert(type(metadata.frames) == "table" and #metadata.frames > 0, "unown icon projection frames are missing")
    local frame = metadata.frames[1]
    local expectedPath = directory .. "/icon-" .. form .. "-" .. frame.frameId .. ".g4im"
    assert(frame.path == expectedPath, "unown icon frame path does not match its declaration")
    icons[form] = {
      image = frame.path,
      width = frame.width,
      height = frame.height,
      offsetX = frame.originX,
      offsetY = frame.originY,
    }
  end
  local messagesById = {}
  for _, entry in ipairs(result("unown-report.messages").entries) do
    messagesById[entry.id] = martTokenize(entry.tokens)
  end
  for _, messageId in ipairs(UnownReportSources.messages.messageIds) do
    assert(messagesById[messageId] ~= nil, "unown-report projection is missing message " .. messageId)
  end
  local fontColors = {}
  for position, entry in ipairs(result("unown-report.palette-font").entries) do
    assert(entry.bank == 0 and entry.index == position - 1, "font palette entries keep bank order")
    fontColors[position - 1] = { r = entry.r, g = entry.g, b = entry.b }
  end
  local function fontTriple(foreground, shadow, background)
    return {
      foreground = assert(fontColors[foreground], "font palette carries its foreground entry"),
      shadow = assert(fontColors[shadow], "font palette carries its shadow entry"),
      background = assert(fontColors[background], "font palette carries its background entry"),
    }
  end
  local manifest = {
    schema = UnownReportCache.SCHEMA,
    backgrounds = backgrounds,
    clips = { book = book, previous = previous, next = nextClips },
    icons = icons,
    messages = messagesById,
    textColors = {
      body = fontTriple(1, 2, 0),
      inscription = fontTriple(1, 2, 0),
      title = fontTriple(7, 15, 0),
      footer = fontTriple(15, 2, 0),
    },
    audio = martCopy(UnownReportSources.audio),
  }
  local dependencies = {
    { name = "assetContract", sha1 = UnownReportCache.FORMAT .. ":" .. UnownReportCache.SCHEMA },
    { name = "unownReportSources", sha1 = Hashing.hashLua(UnownReportSources) },
  }
  local provenance = {
    cacheFormat = UnownReportCache.FORMAT,
    schema = UnownReportCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(UnownReportSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = UnownReportCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = UnownReportCache.referencedPaths(manifest),
  }
end

return {
  families = unownReportFamilies,
  buildUnownReportFinalize = buildUnownReportFinalize,
}
