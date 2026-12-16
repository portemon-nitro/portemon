-- Byte-backed acceptance for the startup-title family. One synthetic
-- NDS carries the demo-title archive with BOTH editions' member sets
-- (the soulsilver pattern/color members swapped relative to
-- heartgold, the soulsilver pattern trackless, the soulsilver sparkle
-- untextured) plus a messages archive whose bank 719 prompt exercises
-- the ALN_CENTER control; the Lua recipe leaves plus the emit.bundle
-- root must publish a manifest and asset set equal to
-- TitleScreenCompiler over the same bytes for each edition, through
-- StartupAssetCache.loadTitle. The manifest carries a finalize-stamped
-- generationId (the oracle writer stamped it), so parity is modulo
-- that stamp. The root is two-phase (leaf adoption gates the
-- finalizer) with no source-plan gate and no field-font job edge.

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

local function charFile(seed)
  local tiles = {}
  for tile = 1, 16 do
    local bytes = {}
    for index = 1, 32 do
      bytes[#bytes + 1] = string.char((((tile - 1) * 32 + index) * 7 + seed * 31) % 256)
    end
    tiles[#tiles + 1] = table.concat(bytes)
  end
  return container("RGCN", {
    block(
      "CHAR",
      u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(16 * 32) .. u32(0x18) .. table.concat(tiles)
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
-- literal bytes), mirroring the oracle test encoder.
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

-- A trackless NSBTP member: the header and target-table words are
-- present (both decoders read them) but the target count byte at
-- record+0x0D is zero, so the decoded animation carries no targets.
local function patTrackless(name)
  local BinaryWriter = require("libs.codec.src.BinaryWriter")
  local NitroBuilder = require("tests.support.NitroBuilder")
  local function name16(text)
    return text .. string.rep("\0", 16 - #text)
  end
  local texNames, plttNames = {}, {}
  for i = 1, 4 do
    texNames[#texNames + 1] = name16("pc_mb." .. i)
    plttNames[#plttNames + 1] = name16("pc_mb." .. i .. "_pl")
  end
  local ofsTexNames = 0x30
  local ofsPlttNames = ofsTexNames + #table.concat(texNames)
  local bw = BinaryWriter.new()
  bw:bytes("M\0PT")
  bw:u16(68)
  bw:u8(4)
  bw:u8(4)
  bw:u16(ofsTexNames)
  bw:u16(ofsPlttNames)
  bw:u16(0x0000) -- numTargets lives in the high byte: zero targets
  bw:u16(0x2C)
  bw:u16(8)
  bw:u16(0x10) -- ofsTargetData: table at record+0x1C
  bw:u32(0x17F)
  bw:u16(0x26)
  bw:u16(1)
  bw:u16(8) -- stride at the table
  bw:u16(0x0C) -- name-table offset
  bw:bytes(name16(name))
  bw:bytes(table.concat(texNames))
  bw:bytes(table.concat(plttNames))
  local record = bw:tostring()
  local entries = { { name = name, data = u32(0) } }
  local probe = NitroBuilder.dict(entries)
  local sized = { { name = name, data = u32(8 + #probe) } }
  local body = NitroBuilder.dict(sized) .. record
  return NitroBuilder.file("BTP0", { { magic = "PAT0", body = body } })
end

local function promptBank719()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local charmap = require("romdump.src.catalog.hgss.charmap")
  local reverse = {}
  for code, text in pairs(charmap.glyphs) do
    if #text == 1 then
      reverse[text] = code
    end
  end
  local units = { 0xFFFE, 0x0205, 0 }
  for index = 1, #"TOUCH TO START" do
    local code = assert(reverse[("TOUCH TO START"):sub(index, index)], "prompt glyph exists in the charmap")
    units[#units + 1] = code
  end
  units[#units + 1] = 0xFFFF
  return FieldMessageBank.encodeForTests({ units }, 0x1234)
end

local function titleNarc()
  local AnimationFixture = require("tests.support.AnimationFixture")
  local NsbmdFixture = require("tests.support.NsbmdFixture")
  local Tex0Fixture = require("tests.support.Tex0Fixture")
  local cfg = require("romdump.src.config.StartupSources")
  local members = {}
  local function texturedModel(name, seed)
    local tex = name .. "_tex"
    local pal = name .. "_pal"
    return NsbmdFixture.build({
      modelName = name,
      textureName = tex,
      paletteName = pal,
      origWidth = 8,
      origHeight = 8,
      embeddedTex0 = Tex0Fixture.block({ textures = { tex }, palettes = { pal } }),
    })
  end
  local function fillSurface(spec, seed, rows, wrapChar)
    members[spec.char] = wrapChar and lz10Literal(charFile(seed)) or charFile(seed)
    members[spec.screen] = screenFile(seed + 1, rows)
    members[spec.palette] = paletteFile(seed + 2)
  end

  local hg = cfg.TITLE_RESOURCES.heartgold
  members[hg.model] = texturedModel("hg_title", 1)
  members[hg.clips.joint] = AnimationFixture.jntConstants()
  members[hg.clips.srt] = AnimationFixture.srtConstRot()
  members[hg.clips.pattern] = AnimationFixture.patPcMb()
  members[hg.clips.color] = AnimationFixture.matFade()
  members[hg.sparkle.model] = texturedModel("hg_sparkle", 2)
  members[hg.sparkle.joint] = AnimationFixture.jntConstants()
  members[hg.sparkle.pattern] = AnimationFixture.patNamed("hg_spark")
  -- The edition logo screen is a full 256 rows tall: the oracle crops
  -- the top 192, and the production compose layer must crop alike.
  fillSurface(hg.surfaces.editionLogo, 11, 32, false)
  fillSurface(hg.surfaces.subscreenLower, 21, 24, true)

  local ss = cfg.TITLE_RESOURCES.soulsilver
  members[ss.model] = texturedModel("ss_title", 3)
  members[ss.clips.joint] = AnimationFixture.jntConstants()
  members[ss.clips.srt] = AnimationFixture.srtSpin()
  members[ss.clips.pattern] = patTrackless("ss_pat")
  members[ss.clips.color] = AnimationFixture.matFade()
  -- Lugia's sparkle mesh is untextured in retail (no TEX0 section).
  members[ss.sparkle.model] = NsbmdFixture.build({ modelName = "ss_sparkle", untextured = true })
  members[ss.sparkle.joint] = AnimationFixture.jntConstants()
  members[ss.sparkle.pattern] = AnimationFixture.patNamed("ss_spark")
  fillSurface(ss.surfaces.editionLogo, 31, 32, true)
  fillSurface(ss.surfaces.subscreenLower, 41, 24, false)
  return narc(members, 43)
end

local function messagesNarc()
  return narc({ [719] = promptBank719() }, 719)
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
  put({ "a", "0", "4" }, "6", titleNarc())
  put({ "a", "0", "2" }, "7", messagesNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes, versionId, sha1)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-startup-title-" .. versionId)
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
  return RomSource.fromString(bytes, "synthetic-startup-title-sha"):sha1()
end

local function titleFamilies(versionId)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create(versionId):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "startup-title" or family.name:sub(1, 14) == "startup-title." then
      families[#families + 1] = family
    end
  end
  Assert.isTrue(#families >= 5, "ProductionPlan owns the startup-title leaves and root")
  return families
end

local function profile(runtime, families, romSha1)
  return {
    versionId = "native-startup-title-contract",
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
    Assert.isTrue(ticket:status().state ~= "failed", "startup-title source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "startup-title source admission settles")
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

local function collectTitlePaths(value, out)
  if type(value) == "table" then
    for _, child in pairs(value) do
      collectTitlePaths(child, out)
    end
  elseif type(value) == "string" and value:sub(1, 31) == "assets/generated/startup/title/" then
    out[value] = true
  end
end

local function runEdition(versionId)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
  local TitleScreenCompiler = require("romdump.src.digest.startup.TitleScreenCompiler")
  local romBytes = fixtureNdsBytes()
  local sha1 = sha1Of(romBytes)
  local oracleFs = openOracleRom(romBytes, versionId, sha1)
  local oracle = assert(TitleScreenCompiler.compile(oracleFs, versionId))
  oracleFs:close()
  if versionId == "soulsilver" then
    Assert.isNil(oracle.manifest.clips.pattern, "oracle soulsilver has no pattern animation (trackless PAT0)")
  else
    Assert.isTrue(oracle.manifest.clips.pattern ~= nil, "oracle heartgold pattern animation is compiled")
  end

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "startup-title.nds",
    format = "nds",
  }, {
    {
      id = "startup-title-fixture",
      label = "Startup-title fixture",
      displayName = "Synthetic startup-title source",
      sha1 = sha1,
      gameCode = "IPKE",
      expectedSize = #romBytes,
    },
  }, "startup-title-fixture")
  awaitSource(sourceTicket)
  local session = producer:select(profile(runtime, titleFamilies(versionId), sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)

  local plan = ProductionPlan.create(versionId)
  plan.version.sha1 = sha1
  Assert.deepEqual(plan:reference("startup-title"), { family = "startup-title", selector = {} },
    "startup-title reference carries the empty selector")
  local pending, prerequisites = plan:request("startup-title")
  Assert.isNil(pending, "the root waits for its leaves (no source-plan gate)")
  Assert.isTrue(#prerequisites >= 5, "phase one surfaces the startup-title leaves")
  local prereqSet = refSet(prerequisites)
  Assert.isNil(prereqSet["source-plan"], "no source-plan prerequisite")
  Assert.isNil(prereqSet["field-font"], "milestone sibling field-font is not a job edge")

  for _, leafRef in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(leafRef.family), "leaf request for " .. leafRef.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(leafRef).metadata
    Assert.isTrue(metadata ~= nil, "leaf projects its result: " .. leafRef.family)
    Assert.isTrue(plan:adoptResult(leafRef, metadata), "leaf result adopts: " .. leafRef.family)
  end

  local phase2 = assert(plan:request("startup-title"), "the root finalizes once the leaves are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "startup-title" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the startup-title finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the root carries its finalize payload")
  Assert.deepEqual(refSet(finalizeJob.depends), refSet(prerequisites),
    "the root depends only on its leaves")
  awaitReady(session, session:request(phase2, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local productionManifest = cache:loadLua(StartupAssetCache.titlePath())
  Assert.isTrue(
    type(productionManifest) == "table" and type(productionManifest.generationId) == "string"
      and productionManifest.generationId ~= "",
    "production title manifest carries its generation stamp"
  )
  local expectedManifest = {}
  for key, value in pairs(oracle.manifest) do
    expectedManifest[key] = value
  end
  expectedManifest.generationId = productionManifest.generationId
  Assert.deepEqual(productionManifest, expectedManifest, "startup-title manifest matches the oracle (modulo stamp)")
  local readback, readbackErr = StartupAssetCache.loadTitle(cache, versionId)
  Assert.notNil(readback, "production title passes loadTitle readback: " .. tostring(readbackErr))
  for path, bytes in pairs(oracle.files) do
    Assert.equal(cache:read(path), bytes, "startup-title asset bytes match the oracle at " .. path)
  end
  local productionPaths = {}
  collectTitlePaths(productionManifest, productionPaths)
  local oraclePaths = {}
  for path in pairs(oracle.files) do
    oraclePaths[path] = true
  end
  Assert.deepEqual(productionPaths, oraclePaths, "production references exactly the oracle assets")
  producer:shutdown()
end

function T.startup_title_recipe_publishes_the_oracle_bundle_heartgold()
  runEdition("heartgold")
end

function T.startup_title_recipe_publishes_the_oracle_bundle_soulsilver()
  runEdition("soulsilver")
end

function T.production_plan_registers_the_startup_title_recipe()
  local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
  local cfg = require("romdump.src.config.StartupSources")
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local families = titleFamilies(versionId)
    local root
    local leaves = {}
    for _, family in ipairs(families) do
      if family.name == "startup-title" then
        root = family
      else
        leaves[family.name] = family
      end
    end
    root = assert(root, "the startup-title root family is registered")
    Assert.equal(root.operation, "emit.bundle")
    Assert.deepEqual(root.sources, {}, "startup-title root reads no source")
    Assert.deepEqual(root.parameters, {}, "startup-title root carries no frozen parameters")
    Assert.deepEqual(root.outputs, {
      manifest = { kind = "file", path = StartupAssetCache.titlePath() },
    }, "startup-title root owns the manifest only (no marker)")
    local modelLeaf = assert(leaves["startup-title.model"], "the model leaf is registered")
    Assert.equal(modelLeaf.operation, "nitro.g3d.model")
    Assert.equal(
      modelLeaf.parameters.memberId,
      cfg.TITLE_RESOURCES[versionId].model,
      "model member follows the edition record"
    )
    local clipMembers = {}
    for _, clip in ipairs(modelLeaf.parameters.clips) do
      clipMembers[clip.id] = clip.source.memberId
    end
    for field, memberId in pairs(cfg.TITLE_RESOURCES[versionId].clips) do
      Assert.equal(clipMembers["title:" .. field], memberId, "clip member follows the edition record: " .. field)
    end
  end
end

return { metadata = { capabilities = {} }, tests = T }
