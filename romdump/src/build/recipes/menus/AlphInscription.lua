-- Ruins of Alph inscription recipe: Lua-owned composition over generic
-- operations. Leaf jobs render the legend screen, project its palette
-- entries and bank-198 message words, and measure the screen layer;
-- buildAlphInscriptionFinalize assembles the manifest, provenance and
-- marker emitted by the emit.bundle root.

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local AlphInscriptionCache = require("libs.assets.src.AlphInscriptionCache")
local AlphInscriptionSources = require("romdump.src.config.AlphInscriptionSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martScreenLayer = require("romdump.src.build.recipes.menus.Mart").martScreenLayer
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local function alphInscriptionFamilies(version)
  local archive = HgssArchives.resolve(AlphInscriptionSources.archive.symbol, version.id)
  local messages = HgssArchives.resolve(AlphInscriptionSources.messages.archive.alias, version.id)
  local members = AlphInscriptionSources.archive.members
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end
  add({
    name = "alph-inscription.screen",
    operation = "nitro.g2d.screen",
    sources = {
      character = member(members.character),
      palette = member(members.palette),
      screen = member(members.screen),
    },
    parameters = { transparentZero = true, backdrop = false },
    outputs = { image = { kind = "file", path = AlphInscriptionCache.assetDir() .. "/screen.g4im" } },
    size = "normal",
  })
  add({
    name = "alph-inscription.metrics",
    operation = "raster.metrics",
    sources = {},
    parameters = {
      images = {
        martScreenLayer(member(members.character), member(members.palette), member(members.screen)),
      },
    },
    outputs = {},
    size = "normal",
  })
  local paletteEntries = {}
  for index = 0, 15 do
    paletteEntries[#paletteEntries + 1] = index
  end
  add({
    name = "alph-inscription.palette",
    operation = "nitro.g2d.palette",
    sources = { palette = member(members.palette) },
    parameters = { banks = { 0 }, entries = paletteEntries },
    outputs = {},
    size = "normal",
  })
  add({
    name = "alph-inscription.messages",
    operation = "hgss.message_entries",
    sources = { archive = martNarcMember(messages.path, AlphInscriptionSources.messages.bank) },
    parameters = {
      messageIds = AlphInscriptionSources.messages.messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "alph-inscription",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = AlphInscriptionCache.manifestPath() },
      provenance = { kind = "file", path = AlphInscriptionCache.provenancePath() },
      marker = { kind = "file", path = AlphInscriptionCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function buildAlphInscriptionFinalize(results, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  local function result(name)
    return assert(results[name], "alph-inscription finalize needs adopted results for " .. name)
  end
  local metrics = result("alph-inscription.metrics")
  local layerSize = assert(metrics.imageSizes[1], "alph-inscription finalize needs the screen size")
  assert(
    layerSize.width == 256 and layerSize.height >= 192,
    "the legend screen must publish the native 256-wide pane raster"
  )

  local palette = {}
  for _, entry in ipairs(assert(result("alph-inscription.palette").entries, "inscription palette entries are missing")) do
    assert(entry.bank == 0, "inscription palette entries keep bank order")
    palette[entry.index + 1] = { r = entry.r, g = entry.g, b = entry.b }
  end
  assert(#palette == 16, "inscription palette projection carries its bank")

  local messages = {}
  for _, entry in ipairs(assert(result("alph-inscription.messages").entries, "inscription message entries are missing")) do
    messages[entry.id] = martTokenize(entry.tokens)
  end
  for _, messageId in ipairs(AlphInscriptionSources.messages.messageIds) do
    assert(messages[messageId] ~= nil, "inscription messages are incomplete: " .. messageId)
  end

  local windowSource = AlphInscriptionSources.window
  local manifest = {
    schema = AlphInscriptionCache.SCHEMA,
    screen = {
      image = AlphInscriptionCache.assetDir() .. "/screen.g4im",
      width = layerSize.width,
      height = layerSize.height,
      offsetX = 0,
      offsetY = 0,
    },
    palette = palette,
    messages = messages,
    window = {
      x = windowSource.x,
      y = windowSource.y,
      width = windowSource.width,
      height = windowSource.height,
      foregroundIndex = windowSource.foregroundIndex,
      shadowIndex = windowSource.shadowIndex,
      backgroundIndex = windowSource.backgroundIndex,
    },
  }
  local dependencies = {
    {
      name = "assetContract",
      sha1 = AlphInscriptionCache.FORMAT .. ":" .. AlphInscriptionCache.SCHEMA,
    },
    { name = "alphInscriptionSources", sha1 = Hashing.hashLua(AlphInscriptionSources) },
  }
  local provenance = {
    cacheFormat = AlphInscriptionCache.FORMAT,
    schema = AlphInscriptionCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(AlphInscriptionSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = AlphInscriptionCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = AlphInscriptionCache.referencedPaths(manifest),
  }
end

return {
  families = alphInscriptionFamilies,
  buildAlphInscriptionFinalize = buildAlphInscriptionFinalize,
}
