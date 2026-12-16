-- Byte-backed acceptance for the opening-scene selector family. One
-- synthetic NDS carries the opening archive with both editions' scene
-- members, the scene 3 town models, and the scene 4 SPL member; the
-- Lua recipe leaves plus the selector-scoped emit.bundle
-- root must publish a manifest and asset set equal to
-- OpeningMovieCompiler over the same bytes for the requested scene,
-- through StartupAssetCache.loadOpeningScene. The manifest carries a
-- finalize-stamped generationId (the oracle writer stamped it), so
-- parity is modulo that stamp. The root is two-phase (the selected
-- scene's leaf adoptions gate the finalizer) with no source-plan gate.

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
    math.floor(value / 16777216) % 256,
    math.floor(value / 65536) % 256
  )
end

local function block(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end

local function container(magic, parts)
  local body = table.concat(parts)
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #body) .. u16(0x10) .. u16(#parts) .. body
end

local function charFile(seed, tileCount)
  local tiles = {}
  for tile = 1, tileCount do
    local bytes = {}
    for index = 1, 32 do
      bytes[#bytes + 1] = string.char((((tile - 1) * 32 + index) * 7 + seed * 31) % 256)
    end
    tiles[#tiles + 1] = table.concat(bytes)
  end
  return container("RGCN", {
    block(
      "CHAR",
      u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(tileCount * 32) .. u32(0x18) .. table.concat(tiles)
    ),
  })
end

local function paletteFile(seed)
  local colors = {}
  for slot = 0, 255 do
    colors[#colors + 1] = u16((slot * 733 + seed * 101 + 41) % 0x8000)
  end
  colors = table.concat(colors)
  local payload = "TTLP" .. u32(24 + #colors) .. u32(3) .. u32(0) .. u32(#colors) .. u32(16) .. colors
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #payload) .. u16(0x10) .. u16(1) .. payload
end

local function screenFile(seed, rows)
  local entries = {}
  for row = 0, rows - 1 do
    for column = 0, 31 do
      local tile = (row * 3 + column + seed) % 16
      local pal = (row + column + seed) % 4
      entries[#entries + 1] = u16(tile + pal * 4096)
    end
  end
  return container("RCSN", {
    block("SCRN", u16(256) .. u16(rows * 8) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)),
  })
end

-- Minimal LZ10 literal-only encoder (header plus one flag byte per eight
-- literal bytes).
local function lz10Literal(bytes)
  local parts = { string.char(0x10, #bytes % 256, math.floor(#bytes / 256) % 256, math.floor(#bytes / 65536) % 256) }
  local offset = 1
  while offset <= #bytes do
    local group = bytes:sub(offset, offset + 7)
    parts[#parts + 1] = string.char(0)
    parts[#parts + 1] = group
    offset = offset + 8
  end
  return table.concat(parts)
end

local function narc(members, maxMemberId)
  local list = {}
  for memberId = 0, maxMemberId do
    list[memberId + 1] = members[memberId] or "\0"
  end
  local bytes = NarcBuilder.build(list)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

-- Sprite bank: three cells (8x8 object, objectless, 16x16 object) and
-- two sequences mixing them, so filmstrip padding and the transparent
-- blank frame are both exercised.
local function spriteBank(seed)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cells = G2dBankFixture.cellBank({
    { { x = 0, y = 0, tile = 0, pal = 0, shape = 0, size = 0 } },
    {},
    { { x = 0, y = 0, tile = 1, pal = 0, shape = 0, size = 1 } },
  })
  local anims = G2dBankFixture.animBank({
    { { cell = 0, duration = 3 }, { cell = 1, duration = 5 }, { cell = 2, duration = 2 } },
    { { cell = 2, duration = 4 }, { cell = 0, duration = 1 } },
  })
  return cells, anims, seed
end

-- Sprite bank with `sequenceCount` played sequences over the shared
-- three-cell bank (8x8 object, objectless, 16x16 object).
local function bankMembers(members, paletteId, charId, cellId, animId, seed, sequenceCount)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cells = G2dBankFixture.cellBank({
    { { x = 0, y = 0, tile = 0, pal = 0, shape = 0, size = 0 } },
    {},
    { { x = 0, y = 0, tile = 1, pal = 0, shape = 0, size = 1 } },
  })
  local sequences = {}
  for sequence = 0, sequenceCount - 1 do
    sequences[#sequences + 1] = {
      { cell = 0, duration = 2 + sequence },
      { cell = 1, duration = 3 + 2 * sequence },
      { cell = 2, duration = 1 + sequence },
    }
  end
  members[paletteId] = paletteFile(seed + 2)
  members[charId] = charFile(seed, 32)
  members[cellId] = cells
  members[animId] = G2dBankFixture.animBank(sequences)
end

local function openingNarc()
  local members = {}
  local function bg(charId, screenId, paletteId, seed, wrap)
    members[charId] = wrap and lz10Literal(charFile(seed, 16)) or charFile(seed, 16)
    members[screenId] = screenFile(seed + 1, 24)
    members[paletteId] = paletteFile(seed + 2)
  end
  -- Scene 1 shared copyright/logo triples.
  bg(4, 12, 0, 11, true)
  bg(4, 14, 0, 11, false)
  members[4] = lz10Literal(charFile(11, 16))
  members[14] = screenFile(12, 24)
  bg(5, 13, 1, 21, false)
  -- Scene 1 heartgold sunrise members.
  bg(6, 15, 0, 31, false)
  bg(7, 16, 1, 41, false)
  members[17] = screenFile(43, 24)
  members[18] = screenFile(44, 24)
  -- Scene 1 soulsilver sunrise members.
  members[2] = paletteFile(52)
  members[3] = paletteFile(63)
  bg(8, 19, 2, 51, false)
  members[9] = charFile(54, 16)
  members[20] = lz10Literal(screenFile(55, 24))
  members[21] = screenFile(56, 24)
  members[22] = screenFile(57, 24)
  -- Scene 1 bird sprite bank, both editions.
  for _, bank in ipairs({ { palette = 23, char = 24, animation = 25, cell = 26, seed = 61 },
    { palette = 27, char = 28, animation = 29, cell = 30, seed = 71 } }) do
    local cells, anims = spriteBank(bank.seed)
    members[bank.palette] = paletteFile(bank.seed + 2)
    members[bank.char] = charFile(bank.seed, 32)
    members[bank.cell] = cells
    members[bank.animation] = anims
  end
  -- Scene 2 panorama members and sprite banks.
  members[32] = paletteFile(112)
  members[33] = charFile(113, 16)
  members[35] = screenFile(114, 24)
  members[37] = screenFile(115, 24)
  members[38] = screenFile(116, 24)
  members[31] = paletteFile(117)
  members[34] = charFile(118, 16)
  members[36] = screenFile(119, 24)
  bankMembers(members, 77, 78, 80, 79, 121, 4)
  bankMembers(members, 73, 74, 76, 75, 131, 6)
  -- Scene 3 sub-engine panorama (with alternates), banks, and towns.
  members[39] = paletteFile(141)
  members[40] = charFile(142, 16)
  members[41] = charFile(143, 16)
  for index, screenId in ipairs({ 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52 }) do
    members[screenId] = screenFile(143 + index, 24)
  end
  bankMembers(members, 65, 66, 68, 67, 161, 1)
  bankMembers(members, 69, 70, 72, 71, 171, 4)
  do
    local AnimationFixture = require("tests.support.AnimationFixture")
    local NsbmdFixture = require("tests.support.NsbmdFixture")
    local Tex0Fixture = require("tests.support.Tex0Fixture")
    local function townModel(name, texName)
      return NsbmdFixture.build({
        modelName = name,
        textureName = texName,
        paletteName = texName .. "_pal",
        origWidth = 8,
        origHeight = 8,
        embeddedTex0 = Tex0Fixture.block({ textures = { texName }, palettes = { texName .. "_pal" } }),
      })
    end
    members[103] = townModel("new-bark-town", "nbark_tex")
    members[100] = townModel("goldenrod-city", "gold_tex")
    members[97] = townModel("ecruteak-city", "ecru_tex")
    for _, clipId in ipairs({ 104, 101, 98 }) do
      members[clipId] = AnimationFixture.jntConstants()
    end
    for _, clipId in ipairs({ 105, 102, 99 }) do
      members[clipId] = AnimationFixture.srtConstRot()
    end
  end
  -- Scene 4 panorama, hand/starter banks.
  members[53] = paletteFile(181)
  members[54] = charFile(182, 16)
  members[58] = screenFile(183, 24)
  members[55] = screenFile(184, 24)
  members[56] = screenFile(185, 24)
  members[57] = screenFile(186, 24)
  bankMembers(members, 81, 82, 84, 83, 191, 3)
  bankMembers(members, 85, 86, 88, 87, 201, 1)
  bankMembers(members, 89, 90, 92, 91, 211, 1)
  bankMembers(members, 93, 94, 96, 95, 221, 1)
  -- Scene 5 panorama (palettes 39/31 are the scene 2/3 members).
  members[59] = charFile(231, 16)
  members[63] = screenFile(232, 24)
  members[61] = screenFile(233, 24)
  members[60] = charFile(234, 16)
  members[62] = screenFile(235, 24)
  members[64] = screenFile(236, 24)
  return narc(members, 105)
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
  put({ "a", "2", "6" }, "2", openingNarc())
  local SplMemberFixture = require("tests.support.SplMemberFixture")
  put({ "a", "0", "5" }, "9", narc({ [4] = SplMemberFixture.member(9, 1) }, 4))
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes, versionId, sha1)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-opening-scene-" .. versionId)
  local version = { id = versionId, sha1 = sha1, gameCode = "IPKE", expectedSize = #bytes }
  local oldForSha1, oldForGameCode = GameVersion.forSha1, GameVersion.forGameCode
  GameVersion.forSha1 = function(candidate)
    return candidate == sha1 and version or nil
  end
  GameVersion.forGameCode = function(candidate)
    return candidate == "IPKE" and version or nil
  end
  local ok, result = pcall(RomFs.open, versionId, source)
  GameVersion.forSha1, GameVersion.forGameCode = oldForSha1, oldForGameCode
  if not ok then
    error(result, 0)
  end
  return assert(result, "synthetic NDS should open as its injected test identity")
end

local function sha1Of(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  return RomSource.fromString(bytes, "synthetic-opening-scene-sha"):sha1()
end

local function openingFamilies(versionId, sceneNumber)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create(versionId):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local prefix = "opening-scene-" .. sceneNumber .. "."
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "opening-scene" or family.name:sub(1, #prefix) == prefix then
      families[#families + 1] = family
    end
  end
  Assert.isTrue(#families >= 3, "ProductionPlan owns the opening-scene leaves and root")
  return families
end

local function profile(runtime, families, romSha1)
  return {
    versionId = "native-opening-scene-contract",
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
  local deadline = love.timer.getTime() + 60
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
    Assert.isTrue(ticket:status().state ~= "failed", "opening-scene source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "opening-scene source admission settles")
    love.timer.sleep(0.001)
  end
end

local function refSet(refs)
  local set = {}
  for _, ref in ipairs(refs) do
    set[ref.family] = true
  end
  return set
end

local function collectScenePaths(value, sceneNumber, out)
  local prefix = "assets/generated/startup/opening/" .. sceneNumber .. "/"
  if type(value) == "table" then
    for _, child in pairs(value) do
      collectScenePaths(child, sceneNumber, out)
    end
  elseif type(value) == "string" and value:sub(1, #prefix) == prefix then
    out[value] = true
  end
end

local function runScene(versionId, sceneNumber)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
  local OpeningMovieCompiler = require("romdump.src.digest.startup.OpeningMovieCompiler")
  local romBytes = fixtureNdsBytes()
  local sha1 = sha1Of(romBytes)
  local oracleFs = openOracleRom(romBytes, versionId, sha1)
  local oracle = assert(OpeningMovieCompiler.compile(oracleFs, versionId, sceneNumber))
  oracleFs:close()

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "opening-scene.nds",
    format = "nds",
  }, {
    {
      id = "opening-scene-fixture",
      label = "Opening-scene fixture",
      displayName = "Synthetic opening-scene source",
      sha1 = sha1,
      gameCode = "IPKE",
      expectedSize = #romBytes,
    },
  }, "opening-scene-fixture")
  awaitSource(sourceTicket)
  local session = producer:select(profile(runtime, openingFamilies(versionId, sceneNumber), sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)

  local plan = ProductionPlan.create(versionId)
  plan.version.sha1 = sha1
  Assert.deepEqual(
    plan:reference("opening-scene", { sceneNumber = sceneNumber }),
    { family = "opening-scene", selector = { sceneNumber = sceneNumber } },
    "opening-scene reference carries the sceneNumber selector"
  )
  local pending, prerequisites = plan:request("opening-scene", { sceneNumber = sceneNumber })
  Assert.isNil(pending, "the root waits for its leaves (no source-plan gate)")
  Assert.isTrue(#prerequisites >= 3, "phase one surfaces the selected scene leaves")
  local prefix = "opening-scene-" .. sceneNumber .. "."
  for _, ref in ipairs(prerequisites) do
    Assert.equal(ref.family:sub(1, #prefix), prefix, "phase one names only the selected scene leaves: " .. ref.family)
  end
  Assert.isNil(refSet(prerequisites)["source-plan"], "no source-plan prerequisite")

  for _, leafRef in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(leafRef.family), "leaf request for " .. leafRef.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(leafRef).metadata
    Assert.isTrue(metadata ~= nil, "leaf projects its result: " .. leafRef.family)
    Assert.isTrue(plan:adoptResult(leafRef, metadata), "leaf result adopts: " .. leafRef.family)
  end

  local phase2 = assert(plan:request("opening-scene", { sceneNumber = sceneNumber }), "the root finalizes once the leaves are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "opening-scene" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the opening-scene finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the root carries its finalize payload")
  Assert.deepEqual(refSet(finalizeJob.depends), refSet(prerequisites), "the root depends only on its leaves")
  awaitReady(session, session:request(phase2, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local productionManifest = cache:loadLua(StartupAssetCache.openingScenePath(sceneNumber))
  Assert.isTrue(
    type(productionManifest) == "table"
      and type(productionManifest.generationId) == "string"
      and productionManifest.generationId ~= "",
    "production opening manifest carries its generation stamp"
  )
  local expectedManifest = {}
  for key, value in pairs(oracle.manifest) do
    expectedManifest[key] = value
  end
  expectedManifest.generationId = productionManifest.generationId
  Assert.deepEqual(
    productionManifest,
    expectedManifest,
    "opening scene manifest matches the oracle (modulo stamp)"
  )
  local readback, readbackErr = StartupAssetCache.loadOpeningScene(cache, sceneNumber, versionId)
  Assert.notNil(readback, "production opening scene passes loadOpeningScene readback: " .. tostring(readbackErr))
  for path, bytes in pairs(oracle.files) do
    Assert.equal(cache:read(path), bytes, "opening scene asset bytes match the oracle at " .. path)
  end
  local productionPaths = {}
  collectScenePaths(productionManifest, sceneNumber, productionPaths)
  local oraclePaths = {}
  for path in pairs(oracle.files) do
    oraclePaths[path] = true
  end
  Assert.deepEqual(productionPaths, oraclePaths, "production references exactly the oracle assets")
  producer:shutdown()
end

function T.opening_scene_recipe_publishes_the_oracle_bundle_heartgold()
  runScene("heartgold", 1)
end

function T.opening_scene_recipe_publishes_the_oracle_bundle_soulsilver()
  runScene("soulsilver", 1)
end

function T.opening_scene_recipe_publishes_the_oracle_bundle_scene2()
  runScene("heartgold", 2)
end

function T.opening_scene_recipe_publishes_the_oracle_bundle_scene3()
  runScene("heartgold", 3)
end

function T.opening_scene_recipe_publishes_the_oracle_bundle_scene4()
  runScene("heartgold", 4)
end

function T.opening_scene_recipe_publishes_the_oracle_bundle_scene5_heartgold()
  runScene("heartgold", 5)
end

function T.opening_scene_recipe_publishes_the_oracle_bundle_scene5_soulsilver()
  runScene("soulsilver", 5)
end

function T.production_plan_registers_the_opening_scene_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local families = openingFamilies(versionId, 1)
    local root
    local leaves = {}
    for _, family in ipairs(families) do
      if family.name == "opening-scene" then
        root = family
      else
        leaves[family.name] = family
      end
    end
    root = assert(root, "the opening-scene root family is registered")
    Assert.equal(root.operation, "emit.bundle")
    Assert.deepEqual(root.sources, {}, "opening-scene root reads no source")
    Assert.deepEqual(root.parameters, {}, "opening-scene root carries no frozen parameters")
    Assert.deepEqual(root.outputs, {
      manifest = { kind = "id", directory = "data/generated/startup/opening/", suffix = ".lua" },
    }, "opening-scene root owns the numbered manifest only (no marker)")
    Assert.equal(
      assert(leaves["opening-scene-1.layer-main-bg0"], "scene 1 layer leaf registered").operation,
      "nitro.g2d.screen"
    )
    Assert.equal(
      assert(leaves["opening-scene-1.sprite-bird-seq0"], "scene 1 sprite leaf registered").operation,
      "nitro.g2d.animation"
    )
    local plan = ProductionPlan.create(versionId)
    Assert.throws(function()
      plan:reference("opening-scene", { sceneNumber = 0 })
    end, "sceneNumber 0 is rejected")
    Assert.throws(function()
      plan:reference("opening-scene", { sceneNumber = 6 })
    end, "sceneNumber 6 is rejected")
  end
end

return { metadata = { capabilities = {} }, tests = T }
