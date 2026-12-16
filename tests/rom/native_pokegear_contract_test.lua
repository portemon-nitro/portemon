-- Byte-backed acceptance for the pokegear family. Synthetic shell, map,
-- configure, phone, radio, sprite-descriptor, list-menu, trainer, and
-- phonebook sources carry every member the Lua oracle consumes; the recipe
-- leaves plus emit.bundle root must publish a bundle deep-equal to
-- PokegearAssetCompiler over the same bytes with reader parity.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local PokegearSources = require("romdump.src.config.PokegearSources")

local T = {}

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function block(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end

local function container(magic, parts)
  local body = table.concat(parts)
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #body) .. u16(0x10) .. u16(#parts) .. body
end

local function charFile(tileCount)
  local tiles = {}
  for index = 1, tileCount * 32 do
    tiles[#tiles + 1] = string.char((index * 7) % 256)
  end
  return container("RGCN", {
    block(
      "CHAR",
      u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(tileCount * 32) .. u32(0x18)
        .. table.concat(tiles)
    ),
  })
end

local function paletteFile(colorCount)
  local colors = {}
  for slot = 0, colorCount - 1 do
    colors[#colors + 1] = u16((slot * 733 + 41) % 0x8000)
  end
  colors = table.concat(colors)
  local payload = "TTLP" .. u32(24 + #colors) .. u32(3) .. u32(0) .. u32(#colors) .. u32(16) .. colors
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #payload) .. u16(0x10) .. u16(1) .. payload
end

local function screenFile(width, height, palette)
  local count = (width / 8) * (height / 8)
  local entries = {}
  local word = (palette or 0) * 4096
  for _ = 1, count do
    entries[#entries + 1] = u16(word)
  end
  return container("RCSN", {
    block("SCRN", u16(width) .. u16(height) .. u32(0) .. u32(count * 2) .. table.concat(entries)),
  })
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-pokegear-contract",
    romSha1 = romSha1 or string.rep("c", 40),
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

local function requestJob(family)
  return { family = family, selector = {}, depends = {} }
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
  local deadline = love.timer.getTime() + 30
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

-- One archive under construction with a kind guard so a selector overlap
-- between roles fails the fixture loudly instead of silently overwriting.
local function archiveBuilder(count)
  local members = {}
  for memberId = 0, count - 1 do
    members[memberId + 1] = "\0"
  end
  local kinds = {}
  local files = {
    char = charFile(64),
    palette = paletteFile(256),
    screen = screenFile(32, 32, 0),
  }
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  files.cell = G2dBankFixture.cellBank({ { { x = 0, y = 0, tile = 0, pal = 0 } } })
  files.anim = G2dBankFixture.animBank({
    { frames = { { cell = 0, duration = 2 } }, playMode = 1 },
    { frames = { { cell = 0, duration = 3 } }, playMode = 1 },
  })
  local builder = {}
  function builder.assign(kind, memberId)
    local previous = kinds[memberId]
    assert(previous == nil or previous == kind, "member " .. memberId .. " assigned as " .. tostring(previous) .. " and " .. kind)
    kinds[memberId] = kind
    members[memberId + 1] = files[kind]
  end
  function builder.triple(selection)
    for _, charMember in ipairs(selection.chars or { selection.char }) do
      builder.assign("char", charMember)
    end
    builder.assign("screen", selection.screen)
    builder.assign("palette", selection.palette)
  end
  function builder.spriteSet(selection, paletteMember)
    builder.assign("char", selection.char)
    builder.assign("cell", selection.cell)
    builder.assign("anim", selection.anim)
    builder.assign("palette", paletteMember)
  end
  function builder.build()
    local bytes = NarcBuilder.build(members)
    return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
  end
  return builder
end

local function shellNarc()
  local builder = archiveBuilder(PokegearSources.archives.shell.memberCount)
  for _, skin in ipairs(PokegearSources.skins) do
    builder.triple(PokegearSources.shellForeground(skin))
    builder.triple(PokegearSources.shellInformation(skin))
    builder.assign("char", 6 + skin)
    builder.assign("palette", 0 + skin)
  end
  builder.assign("cell", PokegearSources.shellCursor.cell)
  builder.assign("anim", PokegearSources.shellCursor.anim)
  return builder.build()
end

local function mapNarc()
  local builder = archiveBuilder(PokegearSources.archives.map.memberCount)
  for _, skin in ipairs(PokegearSources.skins) do
    builder.triple(PokegearSources.mapForeground(skin))
    builder.triple(PokegearSources.mapWorld(skin))
    builder.triple(PokegearSources.mapMarkingPanel(skin))
    builder.triple(PokegearSources.mapMarkingBackdrop(skin))
    builder.triple(PokegearSources.mapUpper(skin))
    builder.triple(PokegearSources.mapPreviews(skin))
    local textMembers = PokegearSources.mapTextMembers(skin)
    builder.assign("palette", textMembers.upper)
    builder.assign("palette", textMembers.lower)
  end
  for _, selection in pairs(PokegearSources.fly) do
    builder.triple(selection)
  end
  builder.assign("palette", PokegearSources.flyTextMembers.upper)
  builder.assign("palette", PokegearSources.flyTextMembers.lower)
  builder.assign("palette", PokegearSources.mapSpritePalette)
  builder.assign("palette", PokegearSources.mapTextBanks.wordMember)
  for _, selection in pairs(PokegearSources.mapSprites) do
    builder.spriteSet(selection, PokegearSources.mapSpritePalette)
  end
  return builder.build()
end

local function configureNarc()
  local builder = archiveBuilder(PokegearSources.archives.configure.memberCount)
  for _, skin in ipairs(PokegearSources.skins) do
    builder.triple(PokegearSources.configureForeground(skin))
    builder.triple(PokegearSources.configurePatch(skin))
  end
  builder.assign("palette", PokegearSources.configureSpritePalette)
  for _, selection in pairs(PokegearSources.configureSprites) do
    builder.spriteSet(selection, PokegearSources.configureSpritePalette)
  end
  return builder.build()
end

local function phoneNarc()
  local builder = archiveBuilder(PokegearSources.archives.phone.memberCount)
  for _, skin in ipairs(PokegearSources.skins) do
    builder.triple(PokegearSources.phoneForeground(skin))
    builder.triple(PokegearSources.phoneUpper(skin))
  end
  builder.assign("palette", PokegearSources.phoneSpritePalette)
  for _, selection in pairs(PokegearSources.phoneSprites) do
    builder.spriteSet(selection, PokegearSources.phoneSpritePalette)
  end
  return builder.build()
end

local function radioNarc()
  local builder = archiveBuilder(PokegearSources.archives.radio.memberCount)
  for _, skin in ipairs(PokegearSources.skins) do
    builder.triple(PokegearSources.radioMain(skin))
    builder.triple(PokegearSources.radioSecond(skin))
    builder.triple(PokegearSources.radioUpper(skin))
  end
  return builder.build()
end

local function resdatListBytes()
  local words = { 7 }
  for _ = 1, 6 do
    words[#words + 1] = 0
  end
  for _ = 1, 6 do
    words[#words + 1] = 4294967294
  end
  local bytes = {}
  for _, word in ipairs(words) do
    bytes[#bytes + 1] = u32(word)
  end
  return table.concat(bytes)
end

local function resdatHeaderBytes()
  local words = {}
  for index = 1, 8 do
    words[index] = 0
  end
  for _ = 1, 8 do
    words[#words + 1] = 4294967294
  end
  local bytes = {}
  for _, word in ipairs(words) do
    bytes[#bytes + 1] = u32(word)
  end
  return table.concat(bytes)
end

local function spriteArchiveNarc()
  local members = {}
  for memberId = 0, PokegearSources.spriteArchive.memberCount - 1 do
    members[memberId + 1] = "\0"
  end
  for _, binding in pairs(PokegearSources.spriteBindings) do
    members[binding.char + 1] = resdatListBytes()
    members[binding.palette + 1] = resdatListBytes()
    members[binding.cell + 1] = resdatListBytes()
    members[binding.anim + 1] = resdatListBytes()
    members[binding.header + 1] = resdatHeaderBytes()
  end
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function listMenuNarc()
  local members = {
    paletteFile(16),
    charFile(4),
  }
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function trainerNarc()
  local members = {}
  for memberId = 1, 1024 do
    members[memberId] = "\0"
  end
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function phonebookBytes()
  local function record(fields)
    return string.char(
      fields.id,
      fields.entryType,
      0,
      fields.trainerClass
    ) .. u16(fields.trainerId)
      .. u16(fields.mapId)
      .. u16(fields.gift)
      .. u16(fields.phoneScriptIfLocal)
      .. string.char(fields.greeting, fields.weekday, fields.timeOfDay, fields.randomGroup)
      .. string.char(fields.weights[1], fields.weights[2], fields.weights[3], fields.weights[4])
  end
  -- One record per phonebook contact id so every definition bank is a
  -- contact bank, plus the exact trigger-contact triples the catalog
  -- references. The id-10 record carries generic headers.
  local contacts = {}
  for id = 0, 74 do
    contacts[#contacts + 1] = { trainerClass = 10, trainerId = 1000 + id, id = id }
  end
  contacts[11] = {
    trainerClass = 55,
    trainerId = 9,
    id = 10,
    entryType = 2,
    mapId = 11,
    gift = 13,
    phoneScriptIfLocal = 17,
    greeting = 1,
    weekday = 0,
    timeOfDay = 1,
    randomGroup = 2,
    weights = { 1, 2, 3, 4 },
  }
  for _, trigger in ipairs({
    { trainerClass = 200, trainerId = 0, id = 0 },
    { trainerClass = 201, trainerId = 0, id = 1 },
    { trainerClass = 201, trainerId = 0, id = 2 },
    { trainerClass = 204, trainerId = 0, id = 6 },
    { trainerClass = 206, trainerId = 0, id = 9 },
    { trainerClass = 205, trainerId = 0, id = 15 },
    { trainerClass = 207, trainerId = 0, id = 24 },
  }) do
    contacts[#contacts + 1] = trigger
  end
  local records = {}
  for index, contact in ipairs(contacts) do
    records[#records + 1] = record({
      id = contact.id,
      entryType = contact.entryType or 1,
      trainerClass = contact.trainerClass,
      trainerId = contact.trainerId,
      mapId = contact.mapId or 7,
      gift = contact.gift or 0,
      phoneScriptIfLocal = contact.phoneScriptIfLocal or index,
      greeting = contact.greeting or 1,
      weekday = contact.weekday or 0,
      timeOfDay = contact.timeOfDay or 0,
      randomGroup = contact.randomGroup or 0,
      weights = contact.weights or { 9, 8, 7, 6 },
    })
  end
  for _, bytes in ipairs(records) do
    assert(#bytes == 20, "phonebook records carry twenty bytes")
  end
  return u32(#records) .. table.concat(records)
end

local function fixtureNdsBytes()
  local tree = { files = {}, dirs = {} }
  local function mkdir(path)
    local node = tree
    for _, segment in ipairs(path) do
      local found
      for _, candidate in ipairs(node.dirs) do
        if candidate.name == segment then
          found = candidate
          break
        end
      end
      if found == nil then
        found = { name = segment, files = {}, dirs = {} }
        node.dirs[#node.dirs + 1] = found
      end
      node = found
    end
    return node
  end
  local function put(path, name, content)
    local node = mkdir(path)
    node.files[#node.files + 1] = { name = name, content = content }
  end
  put({ "a", "1", "4" }, "3", shellNarc())
  put({ "a", "1", "4" }, "4", mapNarc())
  put({ "a", "1", "4" }, "5", configureNarc())
  put({ "a", "1", "4" }, "6", phoneNarc())
  put({ "a", "1", "4" }, "7", radioNarc())
  put({ "a", "1", "7" }, "5", spriteArchiveNarc())
  put({ "a", "1", "6" }, "5", listMenuNarc())
  put({ "a", "0", "5" }, "5", trainerNarc())
  put({ "tel" }, "pmtel_book.dat", phonebookBytes())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-pokegear")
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
  return assert(result, "synthetic NDS should open"), sha1
end

local function pokegearFamilies()
  local Menus = require("romdump.src.build.recipes.Menus")
  local families = {}
  for _, family in ipairs(Menus.families({ id = "heartgold" })) do
    if family.name == "pokegear" or family.name:sub(1, 9) == "pokegear." then
      families[#families + 1] = family
    end
  end
  Assert.isTrue(#families > 1, "pokegear recipe leaves are missing")
  return families
end

function T.pokegear_operation_publishes_the_current_cache_contract()
  local runtime = require("portemon.runtime")
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local PokegearAssetCompiler = require("romdump.src.digest.ui.PokegearAssetCompiler")
  local PokegearCacheWriter = require("romdump.src.digest.ui.PokegearCacheWriter")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(PokegearAssetCompiler.compile(oracleFs, "heartgold"))
  local backend = require("tests.support.FakeCache").new()
  local oracleCache = require("libs.storage.src.CacheFs").forVersion("heartgold", backend)
  Assert.isTrue(
    require("tests.support.ResidentArtifactFixture").publish(oracleCache, "pokegear", "global", function(artifact)
      return PokegearCacheWriter.stage(artifact, oracle)
    end),
    "the real bundle publishes"
  )
  local oracleMarker = PokegearCache.marker(oracle.provenance.versionRomSha1, oracle.dependencyHash)
  Assert.isTrue(PokegearCache.isReady(oracleCache, oracleMarker), "the current cache accepts the Lua bundle")
  oracleFs:close()

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "pokegear.nds", format = "nds",
  }, {{
    id = "pokegear-fixture", label = "Pokegear fixture",
    displayName = "Synthetic pokegear source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "pokegear-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local families = pokegearFamilies()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("pokegear")
  Assert.isNil(phase1, "pokegear waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["pokegear.screen-shell-foreground-skin0"], "phase one surfaces a screen leaf")
  Assert.isTrue(prerequisiteFamilies["pokegear.phonebook"], "phase one surfaces the phonebook leaf")
  Assert.isTrue(prerequisiteFamilies["pokegear.source-facts-phonebook"], "phase one surfaces the catalog facts leaf")
  Assert.isTrue(prerequisiteFamilies["pokegear.resdat-map"], "phase one surfaces a resdat leaf")
  Assert.isNil(prerequisiteFamilies["source-plan"], "pokegear has no source-plan gate")
  Assert.equal(#prerequisites, #families - 1, "phase one surfaces exactly the leaves")
  for _, family in ipairs(families) do
    if family.name ~= "pokegear" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end
  local phase2 = assert(plan:request("pokegear"), "pokegear finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "pokegear" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the pokegear finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the pokegear root carries its finalize payload")
  Assert.equal(#finalizeJob.depends, #families - 1, "the finalizer depends on every leaf")
  awaitReady(session, session:request(phase2, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(PokegearCache.manifestPath()), "native pokegear publishes manifest")
  Assert.deepEqual(emitted, oracle.manifest, "native pokegear manifest matches the Lua oracle")
  local emittedProvenance =
    assert(cache:loadLua(PokegearCache.provenancePath()), "native pokegear publishes provenance")
  Assert.deepEqual(emittedProvenance, oracle.provenance, "native pokegear provenance matches the Lua oracle")
  Assert.equal(cache:read(PokegearCache.markerPath()), oracleMarker, "native pokegear marker matches")
  for _, path in ipairs(PokegearCache.referencedPaths(oracle.manifest)) do
    Assert.equal(cache:read(path), oracle.assets[path], "native pokegear image matches the oracle: " .. path)
  end
  Assert.isTrue(PokegearCache.isReady(cache, oracleMarker), "the current cache accepts the native bundle")
  producer:shutdown()
end

function T.production_plan_registers_the_pokegear_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local plan = ProductionPlan.create("heartgold")
  local profileData = plan:profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local family = assert(byName["pokegear"], "ProductionPlan owns the pokegear family")
  Assert.equal(family.operation, "emit.bundle")
  local distinct = 0
  for _ in pairs(byName) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, #profileData.families, "family names are unique")
  Assert.equal(family.outputs.manifest.path, PokegearCache.manifestPath())
  Assert.equal(family.outputs.provenance.path, PokegearCache.provenancePath())
  Assert.equal(family.outputs.marker.path, PokegearCache.markerPath())
  local leaves = {
    ["pokegear.screen-shell-foreground-skin0"] = "nitro.g2d.screen",
    ["pokegear.screen-map-world-skin0"] = "nitro.g2d.screen",
    ["pokegear.screen-phone-foreground-dim-skin0"] = "nitro.g2d.screen",
    ["pokegear.screen-fly-world"] = "nitro.g2d.screen",
    ["pokegear.metrics-shell"] = "raster.metrics",
    ["pokegear.metrics-map"] = "raster.metrics",
    ["pokegear.palette-phone-list-skin0"] = "nitro.g2d.palette",
    ["pokegear.palette-map-word"] = "nitro.g2d.palette",
    ["pokegear.tiles-fly-menu"] = "nitro.g2d.tiles",
    ["pokegear.animation-map-sprite-markers"] = "nitro.g2d.animation",
    ["pokegear.animation-phone-sprite-dim-phone"] = "nitro.g2d.animation",
    ["pokegear.animation-shell-cursor-flat"] = "nitro.g2d.animation",
    ["pokegear.source-facts-shell"] = "hgss.source_facts",
    ["pokegear.source-facts-phonebook"] = "hgss.source_facts",
    ["pokegear.phonebook"] = "hgss.phonebook",
    ["pokegear.resdat-map"] = "nitro.g2d.resdat_validate",
  }
  for name, operation in pairs(leaves) do
    local leaf = assert(byName[name], "pokegear leaf is registered: " .. name)
    Assert.equal(leaf.operation, operation, "pokegear leaf operation: " .. name)
  end
  -- Two-phase request: exactly the leaves, with no source-plan gate
  -- and no baseline edges.
  local pending, prerequisites = plan:request("pokegear")
  Assert.isNil(pending, "pokegear waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["pokegear.phonebook"], "pokegear leaves surface in phase one")
  Assert.isNil(prerequisiteFamilies["source-plan"], "pokegear carries no source-plan prerequisite")
  Assert.isNil(prerequisiteFamilies["field-font"], "pokegear carries no baseline edge")
end

return { metadata = { capabilities = {} }, tests = T }
