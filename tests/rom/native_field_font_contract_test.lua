-- Byte-backed acceptance for the field-font split: the per-font native
-- leaves plus the emit.bundle root must publish a bundle deep-equal to
-- FieldFontCompiler over the same synthetic font archive, through the
-- current FieldFontCache reader.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-field-font-contract",
    romSha1 = romSha1 or string.rep("b", 40),
    luaDigest = luaDigest,
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = families,
  }
end

local function reference(family)
  return { family = family, selector = {} }
end

local function awaitActive(session)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = session:status()
    if status.state == "active" then
      return
    end
    Assert.isTrue(status.state ~= "failed", "synthetic profile must activate: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, "native profile activation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitReady(session, ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(
        observation.state,
        "ready",
        "native operation must publish its requested outputs: "
          .. tostring(observation.error and observation.error.message or observation.error)
      )
      return
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native operation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitSource(ticket)
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "verified" do
    Assert.isTrue(ticket:status().state ~= "failed", "field-font source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "field-font source admission settles")
    love.timer.sleep(0.001)
  end
end

local function fieldFontFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "field-font" or family.name:sub(1, 16) == "field-font.font-" then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "field-font recipe leaves are missing")
  return families
end

local function leafCount(families)
  local count = 0
  for _, family in ipairs(families) do
    if family.name ~= "field-font" then
      count = count + 1
    end
  end
  return count
end

-- Builds the synthetic cartridge carrying the shared field-font fixture
-- archive at the configured font path, plus the RomFs-shaped oracle source
-- over the same bytes.
local function syntheticRom()
  local NarcBuilder = require("tests.support.NarcBuilder")
  local NdsBuilder = require("tests.support.NdsBuilder")
  local fontMembers = assert(select(5, require("tests.support.FieldFontSourceFixture").build()))
  local members = {}
  for memberId = 0, 7 do
    members[memberId + 1] = fontMembers[memberId] or ""
  end
  local rawFontArchive = NarcBuilder.build(members)
  local fontArchive = rawFontArchive:sub(1, 4) .. string.char(0xFF, 0xFE) .. rawFontArchive:sub(7)
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local fontPath = HgssArchives.resolve("font", "heartgold").path
  local tree = { files = {}, dirs = {} }
  local node = tree
  local parts = {}
  for part in fontPath:gmatch("[^/]+") do
    parts[#parts + 1] = part
  end
  for index = 1, #parts - 1 do
    local child
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == parts[index] then
        child = candidate
        break
      end
    end
    if not child then
      child = { name = parts[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = child
    end
    node = child
  end
  node.files[#node.files + 1] = { name = parts[#parts], content = fontArchive }
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "SYNTHETIC FONT",
    makerCode = "01",
    tree = tree,
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local NdsRom = require("romdump.src.source.NdsRom")
  local RomSource = require("romdump.src.source.RomSource")
  local Narc = require("libs.nds.src.nitro.Narc")
  local Hashing = require("romdump.src.digest.Hashing")
  local FieldFontCompiler = require("romdump.src.digest.ui.FieldFontCompiler")
  local version = {
    id = "heartgold",
    sha1 = sha1,
    gameCode = meta.gameCode,
    expectedSize = #romBytes,
    label = "Synthetic HeartGold",
    displayName = "Synthetic HeartGold",
  }
  local versions = {
    forGameCode = function(code)
      return code == version.gameCode and version or nil
    end,
    forSha1 = function(digest)
      return digest == version.sha1 and version or nil
    end,
  }
  local oracleRom = assert(NdsRom.open(RomSource.fromString(romBytes, "field-font-oracle.nds"), versions))
  local fontFileId
  for fileId, entry in pairs(oracleRom:fileMap()) do
    if entry.sourcePath == fontPath then
      fontFileId = fileId
    end
  end
  Assert.isTrue(fontFileId ~= nil, "the synthetic cartridge maps the configured font archive")
  Assert.equal(
    oracleRom:readFatFile(fontFileId),
    fontArchive,
    "the selected font path points at the complete synthetic NARC bytes"
  )
  local archiveInfo = HgssArchives.resolve("font", "heartgold")
  local oracleNarc = assert(Narc.open(fontArchive, fontPath))
  local oracleRomFs = {
    resolvedNarc = function(_, alias)
      Assert.equal(alias, "font")
      return {
        symbol = archiveInfo.symbol,
        alias = archiveInfo.alias,
        narcId = archiveInfo.narcId,
        fileId = fontFileId,
        path = fontPath,
      }
    end,
    read = function(_, fileId)
      Assert.equal(fileId, fontFileId)
      return fontArchive
    end,
    openNarc = function(_, alias)
      Assert.equal(alias, "font")
      return oracleNarc
    end,
    metadata = function()
      return { sha1 = sha1 }
    end,
    version = function()
      return "heartgold"
    end,
  }
  local oracleBundle = assert(FieldFontCompiler.compile(oracleRomFs, Hashing.sha1hex, Hashing.hashLua))
  oracleRom:release()
  return romBytes, meta, sha1, oracleBundle
end

function T.field_font_recipe_publishes_the_current_reader_bundle()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
  local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
  local romBytes, meta, sha1, oracleBundle = syntheticRom()

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "field-font.nds",
    format = "nds",
  }, {
    {
      id = "field-font-fixture",
      label = "Field font fixture",
      displayName = "Synthetic field-font source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "field-font-fixture")
  awaitSource(sourceTicket)

  local families = fieldFontFamilies()
  local leaves = leafCount(families)
  local session =
    producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("field-font")
  Assert.isNil(phase1, "field-font waits for its leaf projections before finalizing")
  Assert.isTrue(prerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  Assert.equal(#prerequisites, leaves, "phase one surfaces exactly the field-font leaves")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["field-font.font-0"], "phase one surfaces the font 0 leaf")
  Assert.isTrue(prerequisiteFamilies["field-font.font-1"], "phase one surfaces the font 1 leaf")
  Assert.isTrue(prerequisiteFamilies["field-font.font-4"], "phase one surfaces the font 4 leaf")
  Assert.isNil(prerequisiteFamilies["source-plan"], "field-font has no source-plan gate")
  for _, family in ipairs(families) do
    if family.name ~= "field-font" then
      local leafRequest = assert(plan:request(family.name, {}), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      Assert.isTrue(metadata ~= nil, "leaf projection is committed: " .. family.name)
      Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
    end
  end
  local phase2 = assert(plan:request("field-font"), "field-font finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "field-font" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the field-font finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the field-font root carries its finalize payload")
  Assert.equal(#finalizeJob.depends, leaves, "the finalizer depends on every field-font leaf and nothing else")
  awaitReady(session, session:request({
    roots = { reference("field-font") },
    jobs = { {
      family = "field-font",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(FieldFontCache.markerPath())
  Assert.equal(marker, oracleBundle.marker, "field-font marker matches the current Lua compiler")
  local provenance = cache:loadLua(FieldFontCache.provenancePath())
  Assert.equal(provenance.schema, "g4-field-font-provenance-v1", "field-font provenance uses the current writer schema")
  Assert.deepEqual(provenance.dependencies, oracleBundle.dependencies, "field-font provenance dependencies match")
  Assert.isTrue(FieldFontCache.isReady(cache, marker), "all required fonts pass the current cache reader")
  for _, fontId in ipairs(FieldFontCache.REQUIRED_FONT_IDS) do
    local expected = assert(oracleBundle.fonts[fontId])
    local definition = assert(cache:loadLua(FieldFontCache.defPath(fontId)))
    Assert.deepEqual(definition, expected.font, "font definition matches the current Lua compiler")
    local valid, reason = FieldFontCache.validateDefinition(definition)
    Assert.isTrue(valid, "font definition passes its current validator: " .. tostring(reason))
    for _, imageCase in ipairs({
      { path = FieldFontCache.atlasPath(fontId), image = expected.atlas },
      { path = FieldFontCache.maskAtlasPath(fontId), image = expected.maskAtlas },
      { path = FieldFontCache.focusIndicatorsPath(fontId), image = expected.focusIndicators },
    }) do
      local path = imageCase.path
      Assert.isTrue(cache:exists(path, "file"), "reader asset exists: " .. path)
      local imageBytes = assert(cache:readData(path)):getString()
      local expectedBytes =
        RasterImageFormat.encode(imageCase.image.width, imageCase.image.height, imageCase.image.pixels)
      Assert.equal(imageBytes, expectedBytes, "field-font image bytes match the current Lua compiler: " .. path)
    end
  end
  producer:shutdown()
end

function T.production_plan_registers_the_field_font_recipe()
  local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
  local families = fieldFontFamilies()
  local byName = {}
  for _, family in ipairs(families) do
    byName[family.name] = family
  end
  local root = assert(byName["field-font"], "ProductionPlan owns the field-font family")
  Assert.equal(root.operation, "emit.bundle")
  Assert.equal(root.outputs.provenance.path, FieldFontCache.provenancePath())
  Assert.equal(root.outputs.marker.path, FieldFontCache.markerPath())
  Assert.equal(byName["field-font.font-0"].operation, "hgss.field_font")
  Assert.equal(byName["field-font.font-0"].outputs.atlas.path, FieldFontCache.atlasPath(0))
  Assert.equal(byName["field-font.font-1"].outputs.maskAtlas.path, FieldFontCache.maskAtlasPath(1))
  Assert.equal(byName["field-font.font-4"].outputs.focusIndicators.path, FieldFontCache.focusIndicatorsPath(4))

  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local phase1, prerequisites = plan:request("field-font")
  Assert.isNil(phase1, "field-font waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, leafCount(families), "phase one surfaces exactly the field-font leaves")
end

return { metadata = { capabilities = {} }, tests = T }
