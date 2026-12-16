-- Byte-backed acceptance for the field-effects split: native leaves plus
-- the emit.bundle root must publish a bundle deep-equal to
-- FieldEntranceIndicatorCompiler over the synthetic effects ROM, through
-- the current FieldEffectAssetCache reader.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-field-effects-contract",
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
    Assert.isTrue(ticket:status().state ~= "failed", "field-effects source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "field-effects source admission settles")
    love.timer.sleep(0.001)
  end
end

local function fieldEffectsFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "field-effects" or family.name:sub(1, 14) == "field-effects." then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "field-effects recipe leaves are missing")
  return families
end

local function leafCount(families)
  local count = 0
  for _, family in ipairs(families) do
    if family.name ~= "field-effects" then
      count = count + 1
    end
  end
  return count
end

local ORACLE_ALIASES = {
  "field_static_models",
  "NARC_a_1_3_4",
  "area_data",
  "land_data",
  "map_matrices",
  "area_build_config",
  "building_textures",
  "interior_build_models",
  "interior_build_anim_list",
  "exterior_build_models",
  "exterior_build_anim_list",
  "build_anim",
  "NARC_demo_legend",
  "NARC_a_2_4_3",
  "NARC_a_2_4_4",
  "NARC_a_2_4_5",
  "NARC_application_choose_starter_choose_starter_sub_res",
}

-- Builds the synthetic effects cartridge plus the RomFs-shaped oracle
-- source over the same bytes.
local function syntheticRom()
  local romBytes, meta = require("tests.support.FieldEffectsRomFixture").build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local NdsRom = require("romdump.src.source.NdsRom")
  local RomSource = require("romdump.src.source.RomSource")
  local Narc = require("libs.nds.src.nitro.Narc")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local Hashing = require("romdump.src.digest.Hashing")
  local FieldEntranceIndicatorCompiler = require("romdump.src.digest.field.FieldEntranceIndicatorCompiler")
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
  local oracleRom = assert(NdsRom.open(RomSource.fromString(romBytes, "field-effects-oracle.nds"), versions))
  local fileIdByPath = {}
  for fileId, entry in pairs(oracleRom:fileMap()) do
    fileIdByPath[entry.sourcePath] = fileId
  end
  local archiveInfoByAlias = {}
  local narcByAlias = {}
  for _, alias in ipairs(ORACLE_ALIASES) do
    local info = HgssArchives.resolve(alias, "heartgold")
    local fileId = assert(fileIdByPath[info.path], "the NDS fixture maps source path for " .. alias)
    local bytes = oracleRom:readFatFile(fileId)
    archiveInfoByAlias[alias] = { info = info, fileId = fileId, bytes = bytes }
    narcByAlias[alias] = assert(Narc.open(bytes, info.path))
  end
  local oracleRomFs = {
    resolvedNarc = function(_, alias)
      local source = assert(
        archiveInfoByAlias[alias],
        "the compiler selected a configured source alias: " .. tostring(alias)
      )
      return {
        symbol = source.info.symbol,
        alias = source.info.alias,
        narcId = source.info.narcId,
        fileId = source.fileId,
        path = source.info.path,
      }
    end,
    read = function(_, fileId)
      for _, source in pairs(archiveInfoByAlias) do
        if source.fileId == fileId then
          return source.bytes
        end
      end
      return nil
    end,
    openNarc = function(_, alias)
      return narcByAlias[alias]
    end,
    metadata = function()
      return { sha1 = sha1 }
    end,
    version = function()
      return "heartgold"
    end,
  }
  local oracleBundle = assert(FieldEntranceIndicatorCompiler.compile(oracleRomFs, Hashing.hashLua))
  oracleRom:release()
  return romBytes, meta, sha1, oracleBundle
end

local function openSession(romBytes, meta, sha1, families)
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "field-effects.nds",
    format = "nds",
  }, {
    {
      id = "field-effects-fixture",
      label = "Field effects fixture",
      displayName = "Synthetic field-effects source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "field-effects-fixture")
  awaitSource(sourceTicket)
  local session =
    producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  return producer, session
end

function T.field_effects_recipe_publishes_the_current_reader_bundle()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
  local romBytes, meta, sha1, oracleBundle = syntheticRom()
  local families = fieldEffectsFamilies()
  local leaves = leafCount(families)
  local producer, session = openSession(romBytes, meta, sha1, families)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("field-effects")
  Assert.isNil(phase1, "field-effects waits for its leaf projections before finalizing")
  Assert.isTrue(prerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  Assert.equal(#prerequisites, leaves, "phase one surfaces exactly the field-effects leaves")
  Assert.isNil(prerequisites[1] and prerequisites[1].family == "source-plan" and "source-plan" or nil,
    "field-effects has no source-plan gate")
  for _, family in ipairs(families) do
    if family.name ~= "field-effects" then
      local leafRequest = assert(plan:request(family.name, {}), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      Assert.isTrue(metadata ~= nil, "leaf projection is committed: " .. family.name)
      Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
    end
  end
  local phase2 = assert(plan:request("field-effects"), "field-effects finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "field-effects" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the field-effects finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the field-effects root carries its finalize payload")
  Assert.equal(#finalizeJob.depends, leaves, "the finalizer depends on every field-effects leaf")
  awaitReady(session, session:request({
    roots = { reference("field-effects") },
    jobs = { {
      family = "field-effects",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(FieldEffectAssetCache.markerPath())
  Assert.equal(marker, oracleBundle.marker, "field-effects marker matches the current Lua compiler")
  local index = assert(cache:loadLua(FieldEffectAssetCache.indexPath()))
  Assert.deepEqual(index, oracleBundle.index, "field-effects index matches the current Lua compiler")
  for kind, expected in pairs(oracleBundle.effects) do
    local definition = assert(
      cache:loadLua(FieldEffectAssetCache.definitionPath(kind)),
      "field-effect definition is published: " .. kind
    )
    Assert.deepEqual(definition, expected, "field-effect definition matches the oracle: " .. kind)
  end
  Assert.isTrue(FieldEffectAssetCache.isReady(cache, marker), "the current field-effect cache reader accepts the bundle")
  for sha1Key, bytes in pairs(oracleBundle.meshes) do
    Assert.equal(
      cache:read(FieldEffectAssetCache.geometryPath(sha1Key)),
      bytes,
      "field-effect geometry bank matches the oracle: " .. sha1Key
    )
  end
  for sha1Key, texture in pairs(oracleBundle.textures) do
    if type(texture) == "table" then
      Assert.equal(
        cache:read(FieldEffectAssetCache.imagePath(sha1Key)),
        texture.data,
        "field-effect image matches the oracle: " .. sha1Key
      )
    else
      Assert.equal(
        cache:read(FieldEffectAssetCache.texturePath(sha1Key)),
        texture,
        "field-effect texture bank matches the oracle: " .. sha1Key
      )
    end
  end
  producer:shutdown()
end

function T.field_effects_phase_one_surfaces_only_its_leaves()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local families = fieldEffectsFamilies()
  local leaves = leafCount(families)
  local plan = ProductionPlan.create("heartgold")
  local phase1, prerequisites = plan:request("field-effects")
  Assert.isNil(phase1, "field-effects waits for its leaf projections before finalizing")
  Assert.isTrue(prerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  Assert.equal(#prerequisites, leaves, "phase one surfaces exactly the field-effects leaves")
  for _, prerequisite in ipairs(prerequisites) do
    Assert.isTrue(
      prerequisite.family:sub(1, 14) == "field-effects.",
      "phase one prerequisite is a field-effects leaf: " .. prerequisite.family
    )
    Assert.isTrue(prerequisite.family ~= "source-plan", "field-effects has no source-plan gate")
  end
end

return { metadata = { capabilities = {} }, tests = T }
