-- Byte-backed acceptance for the follower-interactions split: the native
-- catalog leaf plus the emit.bundle root must publish the catalog,
-- provenance and marker deep-equal to FollowerInteractionCompiler over a
-- synthetic cartridge, through the current FollowerInteractionCache
-- reader. The field-effects provider edge is asserted at plan level; the
-- session carries the fourteen reaction definition files as seeded
-- emit.lua_data facts so the finalizer closure validates without running
-- the field-effects graph (easy-chat subset-admission precedent).

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")

local T = {}
local EOS = 0xFFFF

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function setBytes(bytes, offset, chunk)
  return bytes:sub(1, offset) .. chunk .. bytes:sub(offset + #chunk + 1)
end

local function ruleRow(interactionId)
  local row = string.rep("\0", 20)
  row = setBytes(row, 0x0A, u16(interactionId * 64))
  row = setBytes(row, 0x11, string.char(50))
  return row
end

local function zeroProgram()
  local program = string.rep("\0", 52)
  return setBytes(program, 0, u16(0xFFFF))
end

local function programOne()
  local program = zeroProgram()
  program = setBytes(program, 0, u16(2) .. u16(5) .. u16(2379) .. string.char(3, 7))
  program = setBytes(program, 0x28, string.char(1))
  program = setBytes(program, 0x2C, u16(2) .. u16(0))
  program = setBytes(program, 0x30, string.char(0xFE, 3, 1, 2))
  return program
end

local function programTwo()
  local program = zeroProgram()
  program = setBytes(program, 0, u16(0) .. u16(0) .. u16(0) .. string.char(0, 0))
  return program
end

local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function rulesBytes()
  local members = {}
  local common = {}
  for row = 0, 69 do
    common[row + 1] = string.rep("\0", 20)
  end
  common[1] = ruleRow(1)
  common[13] = ruleRow(2)
  members[1] = table.concat(common)
  for memberId = 1, 235 do
    local rows = {}
    for row = 0, 29 do
      rows[row + 1] = string.rep("\0", 20)
    end
    if memberId == 2 then
      rows[1] = ruleRow(1)
    end
    members[memberId + 1] = table.concat(rows)
  end
  return nativeNarc(NarcBuilder.build(members))
end

local function programsBytes()
  local members = {}
  for memberId = 0, 1022 do
    members[memberId + 1] = zeroProgram()
  end
  members[1] = programOne()
  members[2] = programTwo()
  return nativeNarc(NarcBuilder.build(members))
end

local function motionsBytes()
  local members = {}
  for memberId = 0, 107 do
    members[memberId + 1] = string.char(0xFF) .. string.rep("\0", 79)
  end
  members[2] = string.char(1, 3, 0xF0, 0x10, 0, 1, 0, 0) .. string.char(0xFF) .. string.rep("\0", 71)
  return nativeNarc(NarcBuilder.build(members))
end

local function speciesBytes()
  local bytes = {}
  for index = 0, 495 do
    bytes[index + 1] = string.char(index % 256)
  end
  return nativeNarc(NarcBuilder.build({ table.concat(bytes) }))
end

local function namedBank(count, firstGlyph)
  local messages = {}
  for messageId = 0, count - 1 do
    messages[messageId + 1] = { firstGlyph + (messageId % 26), EOS }
  end
  return messages
end

local function messagesBytes()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local members = {}
  for memberId = 0, 281 do
    members[memberId + 1] = FieldMessageBank.encodeForTests({ { EOS } }, memberId)
  end
  members[216 + 1] = FieldMessageBank.encodeForTests(namedBank(100, 0x012B), 216)
  members[217 + 1] = FieldMessageBank.encodeForTests(namedBank(100, 0x0130), 217)
  members[279 + 1] = FieldMessageBank.encodeForTests(namedBank(235, 0x0140), 279)
  members[281 + 1] = FieldMessageBank.encodeForTests(namedBank(1, 0x0150), 281)
  return nativeNarc(NarcBuilder.build(members))
end

local function syntheticRom()
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local Sources = require("romdump.src.config.FollowerInteractionSources")
  local function insertFile(tree, path, content)
    local node = tree
    local segments = {}
    for segment in path:gmatch("[^/]+") do
      segments[#segments + 1] = segment
    end
    for index = 1, #segments - 1 do
      local found
      for _, candidate in ipairs(node.dirs) do
        if candidate.name == segments[index] then
          found = candidate
          break
        end
      end
      if found == nil then
        found = { name = segments[index], files = {}, dirs = {} }
        node.dirs[#node.dirs + 1] = found
      end
      node = found
    end
    node.files[#node.files + 1] = { name = segments[#segments], content = content }
  end
  local tree = { files = {}, dirs = {} }
  insertFile(tree, HgssArchives.resolve(Sources.ARCHIVES.rules, "heartgold").path, rulesBytes())
  insertFile(tree, HgssArchives.resolve(Sources.ARCHIVES.programs, "heartgold").path, programsBytes())
  insertFile(tree, HgssArchives.resolve(Sources.ARCHIVES.motions, "heartgold").path, motionsBytes())
  insertFile(tree, HgssArchives.resolve(Sources.ARCHIVES.speciesClasses, "heartgold").path, speciesBytes())
  insertFile(tree, HgssArchives.resolve("messages", "heartgold").path, messagesBytes())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-follower-interactions")
  local sha1 = source:sha1()
  local version = { id = "heartgold", sha1 = sha1, gameCode = "IPKE", expectedSize = #bytes }
  local oldForSha1, oldForGameCode = GameVersion.forSha1, GameVersion.forGameCode
  GameVersion.forSha1 = function(candidate)
    return candidate == sha1 and version or nil
  end
  GameVersion.forGameCode = function(candidate)
    return candidate == "IPKE" and version or nil
  end
  local ok, result = pcall(RomFs.open, "heartgold", source)
  GameVersion.forSha1, GameVersion.forGameCode = oldForSha1, oldForGameCode
  if not ok then
    error(result, 0)
  end
  return assert(result, "synthetic NDS should open as its injected test identity"), sha1
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-follower-interactions-contract",
    romSha1 = romSha1,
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
    Assert.isTrue(ticket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "synthetic source admission settles")
    love.timer.sleep(0.001)
  end
end

local function followerFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "follower-interactions" or family.name == "follower-interactions.catalog" then
      families[#families + 1] = family
    end
  end
  Assert.equal(#families, 2, "ProductionPlan owns the follower leaf and root families")
  return families
end

local function seedFamilies()
  local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
  local families = {}
  for selector = 1, 14 do
    families[#families + 1] = {
      name = "follower-interactions-test-seed-" .. selector,
      operation = "emit.lua_data",
      sources = {},
      parameters = { value = { kind = "table", entries = {} } },
      outputs = {
        file = {
          kind = "file",
          path = FieldEffectAssetCache.definitionPath("follower_reaction_" .. selector),
        },
      },
      size = "normal",
    }
  end
  return families
end

function T.follower_interactions_recipe_publishes_the_oracle_catalog_and_marker()
  local Cache = require("libs.assets.src.field.FollowerInteractionCache")
  local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
  local Compiler = require("romdump.src.digest.field.FollowerInteractionCompiler")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local romBytes, meta = syntheticRom()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = Compiler.compile(oracleFs)
  oracleFs:close()
  Assert.isTrue(Cache.validateCatalog(oracle.catalog), "oracle catalog satisfies its strict schema")

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "follower-interactions.nds",
    format = "nds",
  }, {
    {
      id = "follower-interactions-fixture",
      label = "Follower interactions fixture",
      displayName = "Synthetic follower interactions source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "follower-interactions-fixture")
  awaitSource(sourceTicket)

  local families = followerFamilies()
  local seeds = seedFamilies()
  for _, seed in ipairs(seeds) do
    families[#families + 1] = seed
  end
  local session = producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local leafRef = reference("follower-interactions.catalog")
  local pending, prerequisites = plan:request("follower-interactions")
  Assert.isNil(pending, "the root waits for its catalog leaf projection")
  Assert.deepEqual(prerequisites, { leafRef }, "phase one surfaces only the catalog leaf")

  local leafRequest = assert(plan:request("follower-interactions.catalog"))
  awaitReady(session, session:request(leafRequest, "required"))
  local metadata = session:lookup(leafRef).metadata
  Assert.isTrue(metadata ~= nil, "the catalog leaf projects its result")
  Assert.isTrue(plan:adoptResult(leafRef, metadata), "catalog projection adopts")

  local seedRefs = {}
  local seedJobs = {}
  for _, seed in ipairs(seeds) do
    seedRefs[#seedRefs + 1] = reference(seed.name)
    seedJobs[#seedJobs + 1] = { family = seed.name, selector = {}, depends = {} }
  end
  awaitReady(session, session:request({ roots = seedRefs, jobs = seedJobs }, "required"))

  local phase2 = assert(plan:request("follower-interactions"), "the root finalizes once the leaf is adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "follower-interactions" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the follower finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the follower root carries its finalize payload")
  local dependsFamilies = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
  end
  Assert.isTrue(dependsFamilies["follower-interactions.catalog"], "the finalizer depends on its leaf")
  Assert.isTrue(dependsFamilies["field-effects"], "the finalizer depends on the field-effects edge")
  local expectedReferences = {}
  for selector = 1, 14 do
    expectedReferences[#expectedReferences + 1] =
      FieldEffectAssetCache.definitionPath("follower_reaction_" .. selector)
  end
  table.sort(expectedReferences)
  Assert.deepEqual(
    finalizeJob.finalize.references,
    expectedReferences,
    "the finalizer references the reaction definitions it names"
  )

  local committedDepends = { leafRef }
  for _, seedRef in ipairs(seedRefs) do
    committedDepends[#committedDepends + 1] = seedRef
  end
  awaitReady(session, session:request({
    roots = { reference("follower-interactions") },
    jobs = { {
      family = "follower-interactions",
      selector = {},
      depends = committedDepends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.equal(cache:read(Cache.markerPath()), oracle.marker, "follower marker matches the Lua compiler")
  Assert.deepEqual(cache:loadLua(Cache.catalogPath()), oracle.catalog, "catalog matches the Lua compiler")
  Assert.deepEqual(
    cache:loadLua(Cache.dir() .. "/provenance.lua"),
    oracle.provenance,
    "provenance matches the Lua compiler"
  )
  Assert.isTrue(Cache.isReady(cache, oracle.marker), "published catalog passes the current readiness reader")
  Assert.isFalse(Cache.isReady(cache, "stale-marker"), "a stale marker never reads as ready")
  producer:shutdown()
end

function T.production_plan_registers_the_follower_interactions_recipe()
  local Cache = require("libs.assets.src.field.FollowerInteractionCache")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local Sources = require("romdump.src.config.FollowerInteractionSources")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(
    plan:reference("follower-interactions"),
    { family = "follower-interactions", selector = {} },
    "root reference carries the empty selector"
  )
  Assert.deepEqual(
    plan:reference("follower-interactions.catalog"),
    { family = "follower-interactions.catalog", selector = {} },
    "leaf reference carries the empty selector"
  )
  Assert.throws(function()
    plan:reference("follower-interactions", { pageId = 1 })
  end, "root rejects a nonempty selector")

  local families = followerFamilies()
  local root, leaf
  for _, family in ipairs(families) do
    if family.name == "follower-interactions" then
      root = family
    else
      leaf = family
    end
  end
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {}, "root reads no source")
  Assert.deepEqual(root.parameters, {}, "root carries no frozen parameters")
  Assert.equal(root.size, "normal")
  Assert.deepEqual(root.outputs, {
    catalog = { kind = "file", path = Cache.catalogPath() },
    provenance = { kind = "file", path = Cache.dir() .. "/provenance.lua" },
    marker = { kind = "file", path = Cache.markerPath() },
  }, "root owns the catalog, provenance and marker")
  Assert.equal(leaf.operation, "hgss.follower_interactions")
  Assert.deepEqual(leaf.outputs, {}, "leaf publishes only its result projection")
  Assert.equal(leaf.size, "normal")
  Assert.equal(
    leaf.sources.rules.path,
    HgssArchives.resolve(Sources.ARCHIVES.rules, "heartgold").path,
    "leaf binds the rules archive"
  )
  Assert.equal(
    leaf.sources.messages.path,
    HgssArchives.resolve("messages", "heartgold").path,
    "leaf binds the messages archive"
  )
end

return { metadata = { capabilities = {} }, tests = T }
