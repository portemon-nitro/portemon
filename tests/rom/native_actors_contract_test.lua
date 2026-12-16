-- Byte-backed acceptance for the actors split: the native
-- hgss.field_actor_visuals leaf plus the emit.bundle root must publish the
-- actor index, provenance, marker, visuals and atlases deep-equal to the
-- FieldActorCompiler + FollowingMonVisualCompiler oracle bundle over a
-- synthetic cartridge, through the current FieldActorCache reader. The
-- zone-events resolvability sweep is asserted in both directions: the
-- production leaf and the oracle reject an unresolvable map spriteId.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local FieldActorsRomFixture = require("tests.support.FieldActorsRomFixture")

local T = {}

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-actors")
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

local function oracleBundle(romFs)
  local FieldActorCompiler = require("romdump.src.digest.actor.FieldActorCompiler")
  local FollowingMonVisualCompiler = require("romdump.src.digest.actor.FollowingMonVisualCompiler")
  local bundle = assert(FieldActorCompiler.compile(romFs))
  local follower = assert(FollowingMonVisualCompiler.compile(romFs))
  return FollowingMonVisualCompiler.mergeIntoActorBundle(bundle, follower)
end

local function profile(runtime, families, romSha1)
  return {
    versionId = "native-actors-contract",
    romSha1 = romSha1,
    luaDigest = "d" .. string.rep("e", 64),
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
  local deadline = love.timer.getTime() + 60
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

local function awaitObservation(session, ticket)
  local deadline = love.timer.getTime() + 120
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      return observation
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native operation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitReady(session, ticket)
  local observation = awaitObservation(session, ticket)
  Assert.equal(
    observation.state,
    "ready",
    "native operation must publish its requested outputs: "
      .. tostring(observation.error and observation.error.message or observation.error)
  )
  return observation
end

local function awaitSource(ticket)
  local deadline = love.timer.getTime() + 60
  while ticket:status().state ~= "verified" do
    Assert.isTrue(ticket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "synthetic source admission settles")
    love.timer.sleep(0.001)
  end
end

local function actorsFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "actors" or family.name == "actors.visuals" then
      families[#families + 1] = family
    end
  end
  Assert.equal(#families, 2, "ProductionPlan owns the actors leaf and root families")
  return families
end

local function openSession(producer, romBytes, meta, sha1)
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "actors.nds",
    format = "nds",
  }, {
    {
      id = "actors-fixture",
      label = "Actors fixture",
      displayName = "Synthetic actors source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "actors-fixture")
  awaitSource(sourceTicket)
  local session = producer:select(profile(require("portemon.runtime"), actorsFamilies(), sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  return session
end

-- Minimal G4IM reader mirroring producer/ui/raster.cpp: mode 1 carries a
-- first-seen palette plus indices, mode 2 raw RGBA.
local function decodeG4im(bytes)
  Assert.equal(bytes:sub(1, 4), "G4IM", "atlas carries the G4IM magic")
  local function u16(offset)
    return bytes:byte(offset) + bytes:byte(offset + 1) * 256
  end
  local function u32(offset)
    return u16(offset) + u16(offset + 2) * 65536
  end
  local mode = u16(7)
  local width = u32(9)
  local height = u32(13)
  if mode == 2 then
    return width, height, bytes:sub(25)
  end
  Assert.equal(mode, 1, "atlas uses a known G4IM mode")
  local paletteCount = u32(17)
  local indices = bytes:sub(25 + paletteCount * 4)
  local pixels = {}
  for i = 1, #indices do
    local paletteOffset = 25 + (indices:byte(i)) * 4
    pixels[i] = bytes:sub(paletteOffset, paletteOffset + 3)
  end
  return width, height, table.concat(pixels)
end

function T.actors_recipe_publishes_the_oracle_bundle()
  local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local romBytes, meta = FieldActorsRomFixture.build()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = oracleBundle(oracleFs)
  oracleFs:close()

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local session = openSession(producer, romBytes, meta, sha1)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local leafRef = reference("actors.visuals")
  local pending, prerequisites = plan:request("actors")
  Assert.isNil(pending, "the root waits for its visuals leaf")
  Assert.deepEqual(prerequisites, { leafRef }, "phase one surfaces only the visuals leaf")

  local leafRequest = assert(plan:request("actors.visuals"))
  awaitReady(session, session:request(leafRequest, "required"))
  local metadata = session:lookup(leafRef).metadata
  Assert.isTrue(metadata ~= nil, "the visuals leaf projects its result")
  Assert.isTrue(plan:adoptResult(leafRef, metadata), "visuals projection adopts")

  local phase2 = assert(plan:request("actors"), "the root finalizes once the leaf is adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "actors" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the actors finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the actors root carries its finalize payload")
  local dependsFamilies = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
  end
  Assert.isTrue(dependsFamilies["actors.visuals"], "the finalizer depends on its leaf")
  Assert.isTrue(finalizeJob.finalize.references ~= nil, "the finalizer references leaf files")
  local referenceSet = {}
  for _, path in ipairs(finalizeJob.finalize.references) do
    referenceSet[path] = true
  end
  Assert.isTrue(
    referenceSet[FieldActorCache.visualPath(29)],
    "the finalizer references a representative visual file"
  )
  Assert.isTrue(
    referenceSet[FieldActorCache.atlasPath(20000)],
    "the finalizer references a follower atlas file"
  )

  awaitReady(session, session:request({
    roots = { reference("actors") },
    jobs = { {
      family = "actors",
      selector = {},
      depends = { leafRef },
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.equal(cache:read(FieldActorCache.markerPath()), oracle.marker, "actors marker matches the Lua oracle")
  Assert.deepEqual(
    cache:loadLua(FieldActorCache.indexPath()),
    oracle.index,
    "index matches the Lua oracle (spriteIds, deferred, runtime)"
  )
  Assert.deepEqual(
    cache:loadLua(FieldActorCache.provenancePath()),
    oracle.provenance,
    "provenance matches the Lua oracle"
  )

  local representatives = {
    FieldActorsRomFixture.REPRESENTATIVES.billboardStaticIdle,
    FieldActorsRomFixture.REPRESENTATIVES.animatedMon,
    FieldActorsRomFixture.REPRESENTATIVES.playerMale,
    FieldActorsRomFixture.REPRESENTATIVES.playerFemale,
    FieldActorsRomFixture.REPRESENTATIVES.staticDescriptor,
    FieldActorsRomFixture.REPRESENTATIVES.drawModeStatic,
    FieldActorsRomFixture.REPRESENTATIVES.legendBird,
    FieldActorsRomFixture.REPRESENTATIVES.nurseBow,
    FieldActorsRomFixture.REPRESENTATIVES.banzai,
    FieldActorsRomFixture.REPRESENTATIVES.reflection,
    FieldActorsRomFixture.REPRESENTATIVES.ripeApricorn,
    FieldActorsRomFixture.REPRESENTATIVES.depletedTree,
    FieldActorsRomFixture.REPRESENTATIVES.fruit,
    FieldActorsRomFixture.REPRESENTATIVES.followerLargeAlternateVisualId,
    FieldActorsRomFixture.REPRESENTATIVES.followerLargeVisualId,
    FieldActorsRomFixture.REPRESENTATIVES.followerSmallVisualId,
  }
  for _, spriteId in ipairs(representatives) do
    Assert.deepEqual(
      cache:loadLua(FieldActorCache.visualPath(spriteId)),
      oracle.visuals[spriteId],
      "visual " .. spriteId .. " matches the Lua oracle"
    )
    local width, height, pixels = decodeG4im(assert(cache:read(FieldActorCache.atlasPath(spriteId))))
    local atlas = assert(oracle.atlases[spriteId], "oracle atlas for " .. spriteId)
    Assert.equal(width, atlas.width, "atlas " .. spriteId .. " width")
    Assert.equal(height, atlas.height, "atlas " .. spriteId .. " height")
    Assert.equal(pixels, atlas.pixels, "atlas " .. spriteId .. " pixels")
  end

  for _, spriteId in ipairs(oracle.index.spriteIds) do
    local visual = cache:loadLua(FieldActorCache.visualPath(spriteId))
    Assert.isTrue(
      FieldActorCache.isValidVisual(visual, spriteId),
      "indexed visual " .. spriteId .. " is valid (followers included)"
    )
  end
  Assert.isTrue(FieldActorCache.isReady(cache, oracle.marker), "published bundle passes the readiness reader")
  Assert.isFalse(FieldActorCache.isReady(cache, "stale-marker"), "a stale marker never reads as ready")
  producer:shutdown()
end

function T.zone_events_sweep_rejects_unresolvable_map_sprites_in_both_compilers()
  local romBytes, meta = FieldActorsRomFixture.build({ zoneObjectSpriteIds = { 9999 } })
  local oracleFs, sha1 = openOracleRom(romBytes)
  local FieldActorCompiler = require("romdump.src.digest.actor.FieldActorCompiler")
  local oracle, oracleErr = FieldActorCompiler.compile(oracleFs)
  oracleFs:close()
  Assert.isNil(oracle, "the oracle rejects an unresolvable map spriteId")
  Assert.isTrue(oracleErr ~= nil, "the oracle rejection is structured")

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local session = openSession(producer, romBytes, meta, sha1)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local leafRequest = assert(plan:request("actors.visuals"))
  local observation = awaitObservation(session, session:request(leafRequest, "required"))
  Assert.equal(observation.state, "failed", "the native leaf rejects the unresolvable map spriteId too")
  producer:shutdown()
end

function T.production_plan_registers_the_actors_recipe()
  local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(plan:reference("actors"), { family = "actors", selector = {} }, "root reference is empty")
  Assert.deepEqual(
    plan:reference("actors.visuals"),
    { family = "actors.visuals", selector = {} },
    "leaf reference is empty"
  )
  Assert.throws(function()
    plan:reference("actors", { spriteId = 1 })
  end, "root rejects a nonempty selector")

  local families = actorsFamilies()
  local root, leaf
  for _, family in ipairs(families) do
    if family.name == "actors" then
      root = family
    else
      leaf = family
    end
  end
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {}, "root reads no source")
  Assert.equal(root.size, "heavy")
  Assert.deepEqual(root.outputs, {
    index = { kind = "file", path = FieldActorCache.indexPath() },
    provenance = { kind = "file", path = FieldActorCache.provenancePath() },
    marker = { kind = "file", path = FieldActorCache.markerPath() },
  }, "root owns the index, provenance and marker")
  Assert.equal(leaf.operation, "hgss.field_actor_visuals")
  Assert.equal(leaf.size, "heavy")
  Assert.deepEqual(leaf.outputs.visuals, {
    kind = "id",
    directory = FieldActorCache.dir() .. "/visuals/",
    suffix = ".lua",
    minDigits = 4,
  }, "leaf publishes visuals by id")
  Assert.deepEqual(leaf.outputs.atlases, {
    kind = "id",
    directory = FieldActorCache.assetDir() .. "/",
    suffix = ".g4im",
    minDigits = 4,
  }, "leaf publishes atlases by id")
end

return { metadata = { capabilities = {} }, tests = T }
