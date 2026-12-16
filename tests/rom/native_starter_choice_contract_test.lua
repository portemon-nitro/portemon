-- Byte-backed acceptance for the starter-choice family. A synthetic NDS
-- carries the choose-starter main archive (four models, four animation
-- clips, the chooser text palette, three backgrounds with non-zero
-- screen palette banks and one LZ10-wrapped pair) and a messages archive
-- whose bank 190 exercises glyphs, a line break, and COLOR controls; the
-- Lua recipe leaves plus the emit.bundle root must publish a manifest,
-- marker, and asset set deep-equal to StarterChoiceAssetCompiler over
-- the same bytes, through StarterChoiceAssetCache readiness. The root
-- is two-phase (leaf adoption gates the finalizer) with no source-plan
-- gate and no species list anywhere in the producer profile.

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

-- Screen entries cycle palette banks 0..3 so the oracle's bank-0 rewrite
-- (and the native force-palette-zero binding) is parity-visible: a
-- wrong-bank render produces different pixels.
local function screenFile(seed)
  local entries = {}
  for row = 0, 23 do
    for column = 0, 31 do
      local tile = (row * 3 + column + seed) % 16
      local pal = (row + column + seed) % 4
      entries[#entries + 1] = u16(tile + pal * 4096)
    end
  end
  return container("RCSN", {
    block("SCRN", u16(256) .. u16(192) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)),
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

local GLYPH_A, GLYPH_B, GLYPH_C = 0x012B, 0x012C, 0x012D
local LF, EOS, EXT, COLOR = 0xE000, 0xFFFF, 0xFFFE, 0xFF00

local function bank190()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local messages = {
    { GLYPH_A, GLYPH_B, LF, GLYPH_C, EOS },
    { EXT, COLOR, 1, 2, GLYPH_A, GLYPH_B, EOS },
    { GLYPH_B, GLYPH_C, EOS },
    { GLYPH_C, EOS },
    { GLYPH_A, LF, GLYPH_B, GLYPH_C, EOS },
    { GLYPH_B, EOS },
    { GLYPH_C, GLYPH_A, EOS },
    { GLYPH_A, GLYPH_C, EOS },
    { EXT, COLOR, 1, 5, GLYPH_B, EOS },
  }
  return FieldMessageBank.encodeForTests(messages, 0x1234)
end

local function mainNarc()
  local AnimationFixture = require("tests.support.AnimationFixture")
  local NsbmdFixture = require("tests.support.NsbmdFixture")
  local Tex0Fixture = require("tests.support.Tex0Fixture")
  local cfg = require("romdump.src.config.StarterChoiceSources")
  local members = {}
  local function model(role)
    local tex = role .. "_tex"
    local pal = role .. "_pal"
    return NsbmdFixture.build({
      modelName = role,
      textureName = tex,
      paletteName = pal,
      origWidth = 8,
      origHeight = 8,
      embeddedTex0 = Tex0Fixture.block({ textures = { tex }, palettes = { pal } }),
    })
  end
  members[cfg.MODEL_MEMBERS.tabletop] = model("tabletop")
  members[cfg.MODEL_MEMBERS.turntable] = model("turntable")
  members[cfg.MODEL_MEMBERS.ball] = model("ball")
  members[cfg.MODEL_MEMBERS.ballEffect] = model("ball_effect")
  members[cfg.ANIM_MEMBERS.effect] = AnimationFixture.matFade()
  members[cfg.ANIM_MEMBERS.open] = AnimationFixture.jntConstants()
  members[cfg.ANIM_MEMBERS.rock] = AnimationFixture.jntConstants()
  members[cfg.ANIM_MEMBERS.turntable] = AnimationFixture.jntConstants()
  members[cfg.CHOOSER_WINDOW_PALETTE_MEMBER] = paletteFile(77)
  members[cfg.INFO_BG_BASE.palette] = paletteFile(11)
  members[cfg.INFO_BG_BASE.char] = charFile(12)
  members[cfg.INFO_BG_BASE.screen] = screenFile(13)
  members[cfg.INFO_BG_OVERLAY.palette] = paletteFile(21)
  members[cfg.INFO_BG_OVERLAY.char] = charFile(22)
  members[cfg.INFO_BG_OVERLAY.screen] = screenFile(23)
  -- The machine pair arrives LZ10-wrapped: stored-byte dependency
  -- hashes must still match the oracle (which hashes before unwrap).
  members[cfg.MACHINE_BG.palette] = lz10Literal(paletteFile(31))
  members[cfg.MACHINE_BG.char] = lz10Literal(charFile(32))
  members[cfg.MACHINE_BG.screen] = screenFile(33)
  return narc(members, 17)
end

local function messagesNarc()
  return narc({ [190] = bank190() }, 190)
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
  put({ "a", "0", "8" }, "2", mainNarc())
  put({ "a", "0", "2" }, "7", messagesNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-starter-choice")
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

local function starterFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "starter-choice" or family.name:sub(1, 15) == "starter-choice." then
      families[#families + 1] = family
    end
  end
  Assert.isTrue(#families >= 5, "ProductionPlan owns the starter-choice leaves and root")
  return families
end

local function profile(runtime, families, romSha1)
  return {
    versionId = "native-starter-choice-contract",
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
    Assert.isTrue(ticket:status().state ~= "failed", "starter-choice source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "starter-choice source admission settles")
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

function T.starter_choice_recipe_publishes_the_oracle_bundle()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local StarterChoiceAssetCache = require("libs.assets.src.StarterChoiceAssetCache")
  local StarterChoiceAssetCompiler = require("romdump.src.digest.newgame.StarterChoiceAssetCompiler")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(StarterChoiceAssetCompiler.compile(oracleFs))
  oracleFs:close()
  Assert.isTrue(
    oracle.dependencies.unresolvedMaterials ~= nil and #oracle.dependencies.unresolvedMaterials == 0,
    "oracle carries no unresolved starter materials"
  )

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "starter-choice.nds",
    format = "nds",
  }, {
    {
      id = "starter-choice-fixture",
      label = "Starter-choice fixture",
      displayName = "Synthetic starter-choice source",
      sha1 = sha1,
      gameCode = "IPKE",
      expectedSize = #romBytes,
    },
  }, "starter-choice-fixture")
  awaitSource(sourceTicket)
  local session = producer:select(profile(runtime, starterFamilies(), sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.deepEqual(plan:reference("starter-choice"), { family = "starter-choice", selector = {} },
    "starter-choice reference carries the empty selector")
  local pending, prerequisites = plan:request("starter-choice")
  Assert.isNil(pending, "the root waits for its leaves (no source-plan gate)")
  Assert.isTrue(#prerequisites >= 5, "phase one surfaces the starter-choice leaves")
  local prereqSet = refSet(prerequisites)
  Assert.isNil(prereqSet["source-plan"], "no source-plan prerequisite")

  for _, leafRef in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(leafRef.family), "leaf request for " .. leafRef.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(leafRef).metadata
    Assert.isTrue(metadata ~= nil, "leaf projects its result: " .. leafRef.family)
    Assert.isTrue(plan:adoptResult(leafRef, metadata), "leaf result adopts: " .. leafRef.family)
  end

  local phase2 = assert(plan:request("starter-choice"), "the root finalizes once the leaves are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "starter-choice" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the starter-choice finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the root carries its finalize payload")
  Assert.deepEqual(refSet(finalizeJob.depends), refSet(prerequisites),
    "the root depends only on its leaves")
  awaitReady(session, session:request(phase2, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.equal(cache:read(StarterChoiceAssetCache.markerPath()), oracle.marker,
    "starter-choice marker matches the oracle")
  Assert.deepEqual(cache:loadLua(StarterChoiceAssetCache.manifestPath()), oracle.manifest,
    "starter-choice manifest matches the oracle")
  for path, bytes in pairs(oracle.assets) do
    Assert.equal(cache:read(path), bytes, "starter-choice asset bytes match the oracle at " .. path)
  end
  local productionPaths = {}
  for _, path in ipairs(StarterChoiceAssetCache.referencedPaths(oracle.manifest)) do
    productionPaths[path] = true
  end
  local oraclePaths = {}
  for path in pairs(oracle.assets) do
    oraclePaths[path] = true
  end
  Assert.deepEqual(productionPaths, oraclePaths, "production references exactly the oracle assets")
  Assert.isTrue(StarterChoiceAssetCache.isReady(cache, oracle.marker),
    "published bundle passes the current readiness reader")
  Assert.isFalse(StarterChoiceAssetCache.isReady(cache, "stale-marker"), "a stale marker never reads as ready")
  producer:shutdown()
end

function T.production_plan_registers_the_starter_choice_recipe()
  local StarterChoiceAssetCache = require("libs.assets.src.StarterChoiceAssetCache")
  local families = starterFamilies()
  local root
  local leaves = {}
  for _, family in ipairs(families) do
    if family.name == "starter-choice" then
      root = family
    else
      leaves[family.name] = family
    end
  end
  root = assert(root, "the starter-choice root family is registered")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {}, "starter-choice root reads no source")
  Assert.deepEqual(root.parameters, {}, "starter-choice root carries no frozen parameters")
  Assert.deepEqual(root.outputs, {
    manifest = { kind = "file", path = StarterChoiceAssetCache.manifestPath() },
    marker = { kind = "file", path = StarterChoiceAssetCache.markerPath() },
  }, "starter-choice root owns manifest and marker")
  Assert.isTrue(leaves["starter-choice.model-tabletop"] ~= nil, "the tabletop leaf is registered")
  Assert.isTrue(leaves["starter-choice.model-ball"] ~= nil, "the ball leaf is registered")
  Assert.isTrue(leaves["starter-choice.background-info-base"] ~= nil, "the info-base leaf is registered")
  Assert.isTrue(leaves["starter-choice.messages"] ~= nil, "the messages leaf is registered")
  Assert.isTrue(leaves["starter-choice.text-palette"] ~= nil, "the text-palette leaf is registered")
  -- The producer owns no candidate species list: no leaf parameter may
  -- carry species-keyed selections.
  for name, leaf in pairs(leaves) do
    for key in pairs(leaf.parameters or {}) do
      Assert.isFalse(
        tostring(key):find("species", 1, true) ~= nil,
        "starter-choice leaf " .. name .. " carries no species selection"
      )
    end
  end
end

return { metadata = { capabilities = {} }, tests = T }
