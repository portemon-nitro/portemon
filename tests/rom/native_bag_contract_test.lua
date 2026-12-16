-- Byte-backed acceptance for the bag family. Synthetic bag_ui/messages/font
-- NARCs carry every member the Lua oracle consumes; the Lua recipe leaves
-- plus the emit.bundle root must publish a bundle deep-equal to
-- BagAssetCompiler over the same bytes with current reader parity.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")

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

-- 4bpp character file with exactly tileCount tiles of patterned bytes.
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

-- 2-byte-entry text screen, tile 0 with the given palette bank everywhere.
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
    versionId = "native-bag-contract",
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

local GLYPH_A, GLYPH_B, GLYPH_C = 0x012B, 0x012C, 0x012D
local EOS = 0xFFFF
local EXT = 0xFFFE
local ITEM_SUBST, QTY_SUBST, QTY_ALIAS, TOTAL_SUBST = 0x0108, 0x0134, 0x0133, 0x0137

local function messageUnits(extra)
  local units = { GLYPH_A, GLYPH_B }
  for _, unit in ipairs(extra or {}) do
    units[#units + 1] = unit
  end
  units[#units + 1] = EOS
  return units
end

local messagesBank -- forward: used by messagesNarc below.
local function messagesNarc()
  local members = {}
  for memberId = 0, 10 do
    members[memberId + 1] = "\0"
  end
  members[10 + 1] = messagesBank()
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

-- Bank 10 carries every message the bag compiler lowers: plain labels,
-- item/quantity/total template substitutions, and line breaks.
messagesBank = function()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local messages = {}
  for index = 0, 101 do
    messages[index + 1] = { EOS }
  end
  local function put(id, extra)
    messages[id + 1] = messageUnits(extra)
  end
  -- Action labels: use(0) toss(1) register(2) give(3) confirm(5) cancel(8) unregister(18) move(75).
  for _, id in ipairs({ 0, 1, 2, 3, 5, 8, 18, 75 }) do
    put(id)
  end
  -- Sale labels: money(80) sell(86).
  put(80)
  put(86)
  -- Move-summary labels: unavailable(25) pp(89) power(90) accuracy(91) category(92) type(101).
  for _, id in ipairs({ 25, 89, 90, 91, 92, 101 }) do
    put(id)
  end
  -- Templates with substitutions.
  put(46, { EXT, ITEM_SUBST, 0 }) -- movePrompt: item
  put(55, { EXT, ITEM_SUBST, 0, GLYPH_C, EXT, QTY_SUBST, 0 }) -- tossConfirm: item + quantity
  put(54, { EXT, ITEM_SUBST, 0, GLYPH_C, EXT, QTY_ALIAS, 0 }) -- tossResult: item + quantity alias
  put(43) -- selectedItem: text only
  put(76, { EXT, ITEM_SUBST, 0 }) -- saleNotSellable: item
  put(77, { EXT, ITEM_SUBST, 0, GLYPH_C, EXT, QTY_SUBST, 0 }) -- saleQuantity: item + quantity
  put(78, { EXT, TOTAL_SUBST, 0 }) -- saleOffer: total
  put(79, { EXT, ITEM_SUBST, 0, GLYPH_C, EXT, TOTAL_SUBST, 0 }) -- saleResult: item + total
  -- One label exercises a line break.
  messages[1] = { GLYPH_A, 0xE000, GLYPH_B, EOS }
  return FieldMessageBank.encodeForTests(messages, 0x1234)
end

local function bagUiNarc()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local AnimationFixture = require("tests.support.AnimationFixture")
  local NsbmdFixture = require("tests.support.NsbmdFixture")
  local Tex0Fixture = require("tests.support.Tex0Fixture")
  local members = {}
  for memberId = 0, 95 do
    members[memberId + 1] = "\0"
  end
  members[7 + 1] = charFile(1)
  members[46 + 1] = charFile(1)
  members[37 + 1] = charFile(26)
  members[51 + 1] = charFile(1)
  members[8 + 1] = paletteFile(16)
  members[41 + 1] = paletteFile(256)
  members[47 + 1] = paletteFile(256)
  members[48 + 1] = paletteFile(256)
  for _, memberId in ipairs({ 54, 9, 94, 93, 43, 39, 44, 42, 45, 52, 53 }) do
    members[memberId + 1] = screenFile(256, 240, 0)
  end
  members[49 + 1] = G2dBankFixture.cellBank({ { { x = 0, y = 0, tile = 0, pal = 0 } } })
  local anims = {}
  for _ = 0, 42 do
    anims[#anims + 1] = 0
  end
  anims[26 + 1] = { frames = { { cell = 0, duration = 2 }, { cell = 0, duration = 2 } }, playMode = 1 }
  anims[28 + 1] = { frames = { { cell = 0, duration = 2 }, { cell = 0, duration = 2 } }, playMode = 1 }
  members[50 + 1] = G2dBankFixture.animBank(anims)
  local hero = NsbmdFixture.build({
    modelName = "bag_hero",
    textureName = "tex0",
    paletteName = "pal0",
    origWidth = 8,
    origHeight = 8,
    embeddedTex0 = Tex0Fixture.block({ textures = { "tex0" }, palettes = { "pal0" } }),
  })
  members[55 + 1] = hero
  members[74 + 1] = hero
  for _, memberId in ipairs({ 57, 58, 59, 60, 61, 62, 63, 64, 76, 77, 78, 79, 80, 81, 82, 83 }) do
    members[memberId + 1] = AnimationFixture.patNamed("bag_pat")
  end
  for _, memberId in ipairs({ 65, 66, 67, 68, 69, 70, 71, 72, 84, 85, 86, 87, 88, 89, 90, 91 }) do
    members[memberId + 1] = AnimationFixture.jntConstants()
  end
  members[73 + 1] = AnimationFixture.matFade()
  members[92 + 1] = AnimationFixture.matFade()
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function fontNarc()
  local members = {}
  for memberId = 0, 8 do
    members[memberId + 1] = "\0"
  end
  members[8 + 1] = paletteFile(16)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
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
  put({ "a", "0", "1" }, "5", bagUiNarc())
  put({ "a", "0", "1" }, "6", fontNarc())
  put({ "a", "0", "2" }, "7", messagesNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-bag")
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

local function bagFamilies()
  local Menus = require("romdump.src.build.recipes.Menus")
  local families = {}
  for _, family in ipairs(Menus.families({ id = "heartgold" })) do
    if family.name == "bag" or family.name:sub(1, 4) == "bag." then
      families[#families + 1] = family
    end
  end
  Assert.isTrue(#families > 1, "bag recipe leaves are missing")
  return families
end

function T.bag_operation_publishes_the_current_cache_contract()
  local runtime = require("portemon.runtime")
  local BagCache = require("libs.assets.src.BagCache")
  local BagAssetSchema = require("libs.assets.src.BagAssetSchema")
  local BagAssetCompiler = require("romdump.src.digest.ui.BagAssetCompiler")
  local BagCacheWriter = require("romdump.src.digest.ui.BagCacheWriter")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(BagAssetCompiler.compile(oracleFs))
  Assert.isTrue(pcall(BagAssetSchema.assertManifest, oracle.manifest), "the Lua oracle manifest passes the schema")
  local backend = require("tests.support.FakeCache").new()
  local oracleCache = require("libs.storage.src.CacheFs").forVersion("heartgold", backend)
  Assert.isTrue(
    require("tests.support.ResidentArtifactFixture").publish(oracleCache, "bag", "global", function(artifact)
      return BagCacheWriter.stage(artifact, oracle)
    end),
    "the real bundle publishes"
  )
  Assert.isTrue(BagCache.isReady(oracleCache, oracle.marker), "the current BagCache accepts the Lua bundle")
  oracleFs:close()

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "bag.nds", format = "nds",
  }, {{
    id = "bag-fixture", label = "Bag fixture",
    displayName = "Synthetic bag source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "bag-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local families = bagFamilies()
  local session =
    producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("bag")
  Assert.isNil(phase1, "bag waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["bag.source-facts"], "phase one surfaces the source-facts leaf")
  Assert.isTrue(prerequisiteFamilies["bag.messages"], "phase one surfaces the message leaf")
  Assert.isTrue(prerequisiteFamilies["bag.hero-male"], "phase one surfaces the hero leaf")
  Assert.isTrue(prerequisiteFamilies["bag.tabs-items"], "phase one surfaces a tab strip leaf")
  Assert.isNil(prerequisiteFamilies["source-plan"], "bag has no source-plan gate")
  Assert.equal(#prerequisites, #families - 1, "phase one surfaces exactly the recipe leaves")
  for _, family in ipairs(families) do
    if family.name ~= "bag" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end
  local phase2 = assert(plan:request("bag"), "bag finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "bag" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the bag finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the bag root carries its finalize payload")
  Assert.equal(#finalizeJob.depends, #families - 1, "the finalizer depends on every bag leaf and nothing else")
  awaitReady(session, session:request({
    roots = { reference("bag") },
    jobs = { {
      family = "bag",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(BagCache.manifestPath()), "native bag operation publishes manifest bytes")
  Assert.deepEqual(emitted, oracle.manifest, "native bag manifest matches the Lua oracle")
  local emittedProvenance =
    assert(cache:loadLua(BagCache.provenancePath()), "native bag operation publishes provenance bytes")
  Assert.deepEqual(emittedProvenance, oracle.dependencies, "native bag provenance matches the Lua oracle")
  Assert.equal(cache:read(BagCache.markerPath()), oracle.marker, "native bag marker matches the Lua oracle")
  for _, path in ipairs(BagCache.referencedPaths(emitted)) do
    Assert.notNil(cache:read(path), "native bag publishes image " .. path)
  end
  for _, path in ipairs(BagCache.referencedPaths(oracle.manifest)) do
    Assert.equal(cache:read(path), oracle.assets[path], "native bag image matches the oracle: " .. path)
  end
  Assert.isTrue(BagCache.isReady(cache, oracle.marker), "the current BagCache accepts the native bundle")
  producer:shutdown()
end

function T.production_plan_registers_the_bag_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local BagCache = require("libs.assets.src.BagCache")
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
  local family = assert(byName["bag"], "ProductionPlan owns the bag family")
  Assert.equal(family.operation, "emit.bundle")
  local distinct = 0
  for _ in pairs(byName) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, #profileData.families, "family names are unique")
  Assert.equal(family.outputs.manifest.path, BagCache.manifestPath())
  Assert.equal(family.outputs.provenance.path, BagCache.provenancePath())
  Assert.equal(family.outputs.marker.path, BagCache.markerPath())
  local leaves = {
    ["bag.upper-base"] = "raster.compose",
    ["bag.tabs-items"] = "raster.compose",
    ["bag.move-items-0"] = "raster.compose",
    ["bag.browse-base-items"] = "raster.compose",
    ["bag.sprite-focus-tabs"] = "nitro.g2d.animation",
    ["bag.clip-selection-entry"] = "nitro.g2d.animation",
    ["bag.animation-metadata"] = "nitro.g2d.animation_metadata",
    ["bag.messages"] = "hgss.message_entries",
    ["bag.source-facts"] = "hgss.source_facts",
    ["bag.hero-male"] = "nitro.g3d.model",
    ["bag.hero-female"] = "nitro.g3d.model",
  }
  for name, operation in pairs(leaves) do
    local leaf = assert(byName[name], "bag leaf is registered: " .. name)
    Assert.equal(leaf.operation, operation, "bag leaf operation: " .. name)
  end
  local hero = assert(byName["bag.hero-male"])
  Assert.equal(hero.outputs.geometryBanks.kind, "key")
  Assert.equal(hero.outputs.textureBanks.kind, "key")
  Assert.equal(hero.outputs.geometryBanks.suffix, ".g4gx")
  Assert.equal(hero.outputs.textureBanks.suffix, ".g4tx")
  -- Bag has no source-plan gate and no prerequisites beyond its leaves.
  local pending, prerequisites = plan:request("bag")
  Assert.isNil(pending, "bag waits for its leaf projections before finalizing")
  for _, prerequisite in ipairs(prerequisites) do
    Assert.isTrue(prerequisite.family ~= "source-plan", "bag carries no source-plan prerequisite")
  end
end

return { metadata = { capabilities = {} }, tests = T }
