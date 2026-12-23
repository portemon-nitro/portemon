-- Bug-contest catch-comparison recipe: Lua-owned composition over
-- generic operations. Leaf jobs render both screens (clipped to the
-- visible band), the panel and cursor sprite sequences, the health
-- bar tiles, the numeric printer glyphs, the ink palettes and the
-- bank messages; buildBugContestSwapFinalize assembles the manifest,
-- provenance and marker emitted by the emit.bundle root.

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local BugContestSwapCache = require("libs.assets.src.BugContestSwapCache")
local BugContestSwapSources = require("romdump.src.config.BugContestSwapSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local function bugContestSwapFamilies(version)
  local archive = HgssArchives.resolve(BugContestSwapSources.archive.alias, version.id)
  local members = BugContestSwapSources.archive.members
  local assetDir = BugContestSwapCache.assetDir()
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end
  local visibleTiles = BugContestSwapSources.archive.visibleHeight / 8
  for _, role in ipairs({ "main", "sub" }) do
    add({
      name = "bug-contest-swap.screen-" .. role,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(members.backgroundChar),
        palette = member(members.backgroundPalette),
        screen = member(members[role .. "Screen"]),
      },
      parameters = {
        transparentZero = true,
        backdrop = true,
        region = { x = 0, y = 0, widthTiles = 32, heightTiles = visibleTiles },
      },
      outputs = { image = { kind = "file", path = assetDir .. "/screen-" .. role .. ".g4im" } },
      size = "normal",
    })
  end
  local function animationLeaf(name, sequenceId, paletteOverride, stem)
    local parameters = {
      sequenceId = sequenceId,
      mapping = BugContestSwapSources.archive.cellMapping,
      emptyCell = "transparent_pixel",
    }
    if paletteOverride ~= nil then
      parameters.paletteOverride = paletteOverride
    end
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(members.objectChar),
        palette = member(members.objectPalette),
        cells = member(members.cells),
        animation = member(members.animation),
      },
      parameters = parameters,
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
  animationLeaf("bug-contest-swap.animation-panel", BugContestSwapSources.archive.panelSequenceId, nil, "panel-0")
  animationLeaf(
    "bug-contest-swap.animation-cursor",
    BugContestSwapSources.archive.cursorSequenceId,
    BugContestSwapSources.archive.cursorPaletteBank,
    "cursor-1"
  )
  local hpRoles = {}
  for role in pairs(BugContestSwapSources.hpBar.bases) do
    hpRoles[#hpRoles + 1] = role
  end
  table.sort(hpRoles)
  for _, role in ipairs(hpRoles) do
    local base = BugContestSwapSources.hpBar.bases[role]
    for fill = 0, BugContestSwapSources.hpBar.fills do
      add({
        name = "bug-contest-swap.hp-" .. role .. "-" .. fill,
        operation = "nitro.g2d.tiles",
        sources = {
          character = member(members.panelChar),
          palette = member(members.backgroundPalette),
        },
        parameters = {
          widthTiles = 1,
          heightTiles = 1,
          entries = { { sourceIndex = base + fill - 1, destX = 0, destY = 0, bank = 0 } },
        },
        outputs = { image = { kind = "file", path = assetDir .. "/hp-" .. role .. "-" .. fill .. ".g4im" } },
        size = "normal",
      })
    end
  end
  local numeric = BugContestSwapSources.numeric
  local fontPath = HgssArchives.resolve(numeric.archive, version.id).path
  local panelInk = BugContestSwapSources.textInk.panel
  local glyphRemap = {
    { value = 1, mapped = panelInk.foreground },
    { value = 2, mapped = panelInk.shadow },
  }
  local function glyphLeaf(name, firstTile, widthTiles, imageName)
    local entries = {}
    for offset = 0, widthTiles - 1 do
      entries[#entries + 1] = {
        sourceIndex = firstTile + offset,
        destX = offset,
        destY = 0,
        bank = 0,
        remap = glyphRemap,
      }
    end
    add({
      name = name,
      operation = "nitro.g2d.tiles",
      sources = {
        character = martNarcMember(fontPath, numeric.member),
        palette = martNarcMember(fontPath, panelInk.member),
      },
      parameters = { widthTiles = widthTiles, heightTiles = 1, entries = entries },
      outputs = { image = { kind = "file", path = assetDir .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  for digit = 0, 9 do
    glyphLeaf("bug-contest-swap.glyph-digit-" .. digit, digit, 1, "digit-" .. digit)
  end
  glyphLeaf("bug-contest-swap.glyph-slash", numeric.slashTile, 1, "slash")
  glyphLeaf("bug-contest-swap.glyph-level", numeric.levelTile, 2, "level")
  for _, role in ipairs({ "main", "panel", "panelMale", "panelFemale" }) do
    local family = role
    local ink = BugContestSwapSources.textInk[role]
    add({
      name = "bug-contest-swap.palette-" .. family,
      operation = "nitro.g2d.palette",
      sources = {
        palette = martNarcMember(HgssArchives.resolve(ink.archive, version.id).path, ink.member),
      },
      parameters = {
        banks = { 0 },
        entries = { ink.foreground, ink.shadow, ink.background },
      },
      outputs = {},
      size = "normal",
    })
  end
  local messageIds = {}
  for messageId = BugContestSwapSources.messages.firstId, BugContestSwapSources.messages.lastId do
    messageIds[#messageIds + 1] = messageId
  end
  add({
    name = "bug-contest-swap.messages",
    operation = "hgss.message_entries",
    sources = {
      archive = martNarcMember(
        HgssArchives.resolve(BugContestSwapSources.messages.archive.alias, version.id).path,
        BugContestSwapSources.messages.bank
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
  add({
    name = "bug-contest-swap",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = BugContestSwapCache.manifestPath() },
      provenance = { kind = "file", path = BugContestSwapCache.provenancePath() },
      marker = { kind = "file", path = BugContestSwapCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function buildBugContestSwapFinalize(results, romSha1, versionId)
  local Hashing = require("romdump.src.build.Hashing")
  local directory = BugContestSwapCache.assetDir()
  local function result(name)
    return assert(results[name], "bug-contest-swap finalize needs adopted results for " .. name)
  end
  local function screenRecord(leafName, stem)
    local metadata = result(leafName)
    local expectedPath = directory .. "/" .. stem .. ".g4im"
    assert(metadata.path == expectedPath, "bug-contest-swap screen path does not match its binding: " .. leafName)
    return {
      path = expectedPath,
      width = metadata.width,
      height = metadata.height,
      origin = { x = 0, y = 0 },
    }
  end
  local screens = {}
  for _, role in ipairs({ "main", "sub" }) do
    local record = screenRecord("bug-contest-swap.screen-" .. role, "screen-" .. role)
    assert(record.width == 256 and record.height == 192, "screen " .. role .. " clips to the visible 256x192")
    screens[role] = record
  end
  local function sequenceRecord(leafName, stem)
    local metadata = result(leafName)
    assert(type(metadata.playMode) == "string" and metadata.playMode ~= "", "bug-contest-swap play mode is missing")
    assert(
      type(metadata.loopStartFrameIdx) == "number"
        and metadata.loopStartFrameIdx >= 0
        and metadata.loopStartFrameIdx < #metadata.frames,
      "bug-contest-swap loop origin is outside the sequence"
    )
    local frames = {}
    for position, frame in ipairs(metadata.frames) do
      local expectedPath = directory .. "/" .. stem .. "-" .. frame.frameId .. ".g4im"
      assert(frame.path == expectedPath, "bug-contest-swap frame path does not match its declaration")
      frames[position] = {
        path = frame.path,
        width = frame.width,
        height = frame.height,
        origin = { x = frame.originX, y = frame.originY },
        duration = frame.duration,
      }
    end
    return { frames = frames, playMode = metadata.playMode, loopStartFrameIdx = metadata.loopStartFrameIdx }
  end
  local animations = {
    panel = sequenceRecord("bug-contest-swap.animation-panel", "panel-0"),
    cursor = sequenceRecord("bug-contest-swap.animation-cursor", "cursor-1"),
  }
  local hpBar = {}
  local hpRegistryRoles = {}
  for role in pairs(BugContestSwapSources.hpBar.bases) do
    hpRegistryRoles[#hpRegistryRoles + 1] = role
  end
  table.sort(hpRegistryRoles)
  for _, role in ipairs(hpRegistryRoles) do
    local tiles = {}
    for fill = 0, BugContestSwapSources.hpBar.fills do
      local metadata = result("bug-contest-swap.hp-" .. role .. "-" .. fill)
      local expectedPath = directory .. "/hp-" .. role .. "-" .. fill .. ".g4im"
      assert(metadata.path == expectedPath, "bug-contest-swap hp tile path does not match its binding")
      tiles[fill] = { path = expectedPath, width = metadata.width, height = metadata.height, origin = { x = 0, y = 0 } }
    end
    hpBar[role] = { tiles = tiles }
  end
  local function glyphRecord(leafName, imageName)
    local metadata = result(leafName)
    local expectedPath = directory .. "/" .. imageName .. ".g4im"
    assert(metadata.path == expectedPath, "bug-contest-swap glyph path does not match its binding: " .. leafName)
    return { path = expectedPath, width = metadata.width, height = metadata.height, origin = { x = 0, y = 0 } }
  end
  local digits = {}
  for digit = 0, 9 do
    digits[digit + 1] = glyphRecord("bug-contest-swap.glyph-digit-" .. digit, "digit-" .. digit)
  end
  local numberGlyphs = {
    advance = 8,
    height = 8,
    digits = digits,
    slash = glyphRecord("bug-contest-swap.glyph-slash", "slash"),
    level = glyphRecord("bug-contest-swap.glyph-level", "level"),
  }
  local messagesById = {}
  for _, entry in ipairs(result("bug-contest-swap.messages").entries) do
    messagesById[entry.id] = martTokenize(entry.tokens)
  end
  local messages = {}
  for messageId = BugContestSwapSources.messages.firstId, BugContestSwapSources.messages.lastId do
    messages[messageId] = assert(messagesById[messageId], "bug-contest-swap message is missing: " .. messageId)
  end
  local palette = {}
  for _, role in ipairs({ "main", "panel", "panelMale", "panelFemale" }) do
    local ink = BugContestSwapSources.textInk[role]
    local entries =
      assert(result("bug-contest-swap.palette-" .. role).entries, "bug-contest-swap palette entries are missing")
    local expected = { ink.foreground, ink.shadow, ink.background }
    local colors = {}
    for position, entry in ipairs(entries) do
      assert(entry.bank == 0 and entry.index == expected[position], "bug-contest-swap palette entries keep order")
      colors[position] = { r = entry.r, g = entry.g, b = entry.b }
    end
    palette[role] = { foreground = colors[1], shadow = colors[2], background = colors[3] }
  end
  local manifest = {
    schema = BugContestSwapCache.SCHEMA,
    versionId = versionId,
    screens = screens,
    animations = animations,
    hpBar = hpBar,
    numberGlyphs = numberGlyphs,
    messages = messages,
    palette = palette,
    audio = { sequences = martCopy(BugContestSwapSources.audio.sequences) },
  }
  local dependencies = {
    { name = "assetContract", sha1 = BugContestSwapCache.FORMAT .. ":" .. BugContestSwapCache.SCHEMA },
    { name = "bugContestSwapSources", sha1 = Hashing.hashLua(BugContestSwapSources) },
  }
  local provenance = {
    cacheFormat = BugContestSwapCache.FORMAT,
    schema = BugContestSwapCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(BugContestSwapSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = BugContestSwapCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = BugContestSwapCache.paths(manifest),
  }
end

return {
  families = bugContestSwapFamilies,
  buildBugContestSwapFinalize = buildBugContestSwapFinalize,
}
