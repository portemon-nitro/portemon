-- Byte-backed acceptance for the intro family. Synthetic intro, naming,
-- and resdat NARCs carry every member the Lua oracle consumes (screen and
-- character banks, cell/animation banks with transformed frames, resdat
-- lists and header rows resolving sets 1/2/5, palette records arranged
-- so the absolute-bank layout assigns the pinned owners); the Lua recipe
-- leaves plus the emit.bundle root must publish the 12 widgets,
-- manifest, provenance and marker deep-equal to IntroAssetCompiler over
-- the same bytes, through the IntroAssetCache readiness reader. The root
-- is two-phase (leaf adoption gates the finalizer) with no source-plan
-- gate, matching the retired baseline job.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local G2dBankFixture = require("tests.support.G2dBankFixture")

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

-- Deterministic 4bpp tiles; `zeroTiles` (1-based tile indexes) are fully
-- transparent so screen alpha crops have content-dependent bounds.
local function charFile(tileCount, zeroTiles)
  zeroTiles = zeroTiles or {}
  local tiles = {}
  for tile = 1, tileCount do
    if zeroTiles[tile] then
      tiles[#tiles + 1] = string.rep("\0", 32)
    else
      local bytes = {}
      for index = 1, 32 do
        bytes[#bytes + 1] = string.char(((tile - 1) * 32 + index) * 7 % 256)
      end
      tiles[#tiles + 1] = table.concat(bytes)
    end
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

-- Screen whose entries come from entryAt(row, column) -> tile index.
local function screenFile(width, height, entryAt)
  local columns, rows = width / 8, height / 8
  local entries = {}
  for row = 0, rows - 1 do
    for column = 0, columns - 1 do
      entries[#entries + 1] = u16(entryAt(row, column))
    end
  end
  return container("RCSN", {
    block("SCRN", u16(width) .. u16(height) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)),
  })
end

local function entryWord(tile, palette)
  return tile + (palette or 0) * 4096
end

local function backgroundScreen()
  -- Every tile is tile 0 under a row-dependent palette bank, so each row
  -- has a dominant opaque color and rows differ across the screen.
  return screenFile(256, 192, function(row)
    return entryWord(0, row % 16)
  end)
end

local function portraitScreen()
  -- Tile 0 block mid-screen, tile 2 top-left, tile 3 bottom-right, the
  -- rest tile 1 (blank in the shrink character sets).
  return screenFile(256, 192, function(row, column)
    if row >= 8 and row < 16 and column >= 4 and column < 12 then
      return entryWord(0, 0)
    end
    if row == 2 and column == 2 then
      return entryWord(2, 0)
    end
    if row == 20 and column == 20 then
      return entryWord(3, 0)
    end
    return entryWord(1, 0)
  end)
end

-- Literal-only LZ10 (0x10 header, zero flag bytes): decodes to the input.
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

local function cellBank()
  return G2dBankFixture.cellBank({
    {
      { x = 0, y = 0, tile = 0, pal = 0 },
      { x = 8, y = 0, tile = 1, pal = 0 },
    },
    {
      { x = -8, y = 8, tile = 2, pal = 0 },
      { x = 8, y = 8, tile = 3, pal = 0 },
      { x = 0, y = 16, tile = 4, pal = 1 },
    },
  })
end

local function genderAnimBank()
  return G2dBankFixture.animBank({
    {
      animType = 1,
      playMode = 1,
      frames = {
        { cell = 0, duration = 4 },
        { cell = 1, duration = 6, rot = 16384, scaleW = 2048, scaleH = 4096, tx = 16, ty = -8 },
        { cell = 0, duration = 3, tx = -4, ty = 8 },
      },
    },
  })
end

local function simpleAnimBank()
  return G2dBankFixture.animBank({
    { frames = { { cell = 0, duration = 5 } }, playMode = 1 },
  })
end

local function ballAnimBank()
  return G2dBankFixture.animBank({
    { frames = { { cell = 0, duration = 2 } }, playMode = 1 },
    {
      animType = 1,
      playMode = 1,
      frames = {
        { cell = 0, duration = 4 },
        { cell = 1, duration = 4, scaleW = 8192, tx = 8 },
      },
    },
    { frames = { { cell = 0, duration = 12 }, { cell = 0, duration = 60 } }, playMode = 2 },
    {
      animType = 1,
      playMode = 1,
      frames = {
        { cell = 1, duration = 7, rot = 8192 },
      },
    },
  })
end

local function namingAnimBank()
  local anims = {}
  for index = 0, 49 do
    if index == 48 then
      anims[#anims + 1] = {
        animType = 1,
        playMode = 1,
        frames = {
          { cell = 0, duration = 4 },
          { cell = 1, duration = 5, tx = 4, ty = 4 },
        },
      }
    elseif index == 49 then
      anims[#anims + 1] = { frames = { { cell = 0, duration = 9 } }, playMode = 1 }
    else
      anims[#anims + 1] = { frames = { { cell = 0, duration = 2 } }, playMode = 1 }
    end
  end
  return G2dBankFixture.animBank(anims)
end

local function introNarc()
  local members = {}
  for memberId = 0, 74 do
    members[memberId + 1] = "\0"
  end
  local function put(memberId, bytes)
    members[memberId + 1] = bytes
  end
  put(0, charFile(64))
  put(1, lz10Literal(paletteFile(256)))
  put(2, paletteFile(256))
  put(3, backgroundScreen())
  put(9, portraitScreen())
  put(10, charFile(8, { [3] = true, [4] = true }))
  put(11, paletteFile(256))
  put(12, charFile(8, { [3] = true, [4] = true }))
  put(16, paletteFile(256))
  put(17, charFile(8, { [3] = true, [4] = true }))
  put(21, paletteFile(256))
  -- Shrink replacement character sets: tile 2 (index 3) and tile 3
  -- (index 4) alternate so the union crop exceeds every single frame.
  put(22, charFile(8, { [2] = true, [4] = true }))
  put(23, charFile(8, { [2] = true, [3] = true }))
  put(24, charFile(8, { [2] = true }))
  put(25, charFile(8, { [2] = true, [4] = true }))
  put(26, charFile(8, { [2] = true, [3] = true }))
  put(27, charFile(8, { [2] = true }))
  put(28, charFile(8, { [2] = true, [4] = true }))
  put(29, charFile(8, { [2] = true, [3] = true }))
  put(30, paletteFile(256))
  put(31, paletteFile(256))
  put(32, charFile(32))
  -- Resolved set members (fileIds named by the resdat lists below).
  put(60, charFile(16))
  put(61, charFile(16))
  put(62, lz10Literal(charFile(16)))
  put(63, genderAnimBank())
  put(64, simpleAnimBank())
  put(65, ballAnimBank())
  put(66, cellBank())
  put(67, cellBank())
  put(68, cellBank())
  -- Palette members: 70 filler main banks, 71/72 selector owners,
  -- 73 ball/marill owner (two banks, LZ10), 74 trailing filler.
  put(70, paletteFile(32))
  put(71, paletteFile(16))
  put(72, paletteFile(16))
  put(73, lz10Literal(paletteFile(32)))
  put(74, paletteFile(16))
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function namingNarc()
  local members = {}
  for memberId = 0, 14 do
    members[memberId + 1] = "\0"
  end
  members[1 + 1] = paletteFile(160)
  members[10 + 1] = charFile(16)
  members[12 + 1] = cellBank()
  members[14 + 1] = namingAnimBank()
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function resourceList(records)
  local parts = { u32(#records) }
  for _, record in ipairs(records) do
    parts[#parts + 1] = u32(record.narcId)
      .. u32(record.fileId)
      .. u32(record.compressed or 0)
      .. u32(record.objectId)
      .. u32(record.vram or 0)
      .. u32(record.bankCount or 0)
  end
  parts[#parts + 1] = u32(0xFFFFFFFE) .. string.rep(u32(0xFFFFFFFE), 5)
  return table.concat(parts)
end

local function resdatNarc()
  local members = {}
  for memberId = 0, 78 do
    members[memberId + 1] = "\0"
  end
  members[24 + 1] = resourceList({
    { narcId = 120, fileId = 63, objectId = 1 },
    { narcId = 120, fileId = 64, objectId = 21 },
    { narcId = 120, fileId = 64, objectId = 22 },
    { narcId = 120, fileId = 65, objectId = 23 },
  })
  members[25 + 1] = resourceList({
    { narcId = 120, fileId = 66, objectId = 1 },
    { narcId = 120, fileId = 66, objectId = 31 },
    { narcId = 120, fileId = 67, objectId = 32 },
    { narcId = 120, fileId = 68, objectId = 33 },
  })
  members[26 + 1] = resourceList({
    { narcId = 120, fileId = 60, objectId = 1 },
    { narcId = 120, fileId = 60, objectId = 11 },
    { narcId = 120, fileId = 61, objectId = 12 },
    { narcId = 120, fileId = 62, compressed = 1, objectId = 13 },
  })
  members[27 + 1] = resourceList({
    { narcId = 120, fileId = 70, objectId = 1, vram = 1, bankCount = 2 },
    { narcId = 120, fileId = 71, objectId = 2, vram = 3, bankCount = 1 },
    { narcId = 120, fileId = 72, objectId = 3, vram = 3, bankCount = 1 },
    { narcId = 120, fileId = 73, compressed = 1, objectId = 7, vram = 1, bankCount = 2 },
    { narcId = 120, fileId = 74, objectId = 9, vram = 2, bankCount = 1 },
  })
  local header = {}
  local function row(charId, paletteId, cellId, animationId)
    return u32(charId) .. u32(paletteId) .. u32(cellId) .. u32(animationId) .. string.rep(u32(0), 4)
  end
  header[#header + 1] = row(1, 1, 1, 1)
  header[#header + 1] = row(11, 2, 31, 21)
  header[#header + 1] = row(12, 3, 32, 22)
  header[#header + 1] = row(1, 1, 1, 1)
  header[#header + 1] = row(1, 1, 1, 1)
  header[#header + 1] = row(13, 7, 33, 23)
  members[78 + 1] = table.concat(header)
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
  put({ "a", "1", "2" }, "0", introNarc())
  put({ "a", "0", "3" }, "1", namingNarc())
  put({ "a", "1", "7" }, "5", resdatNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-intro")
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

local function introFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "intro" or family.name:sub(1, 6) == "intro." then
      families[#families + 1] = family
    end
  end
  Assert.isTrue(#families > 1, "ProductionPlan owns the intro leaves and root")
  return families
end

local function profile(runtime, families, romSha1)
  return {
    versionId = "native-intro-contract",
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

local function awaitSource(ticket)
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "verified" do
    Assert.isTrue(ticket:status().state ~= "failed", "intro source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "intro source admission settles")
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

function T.intro_recipe_publishes_the_oracle_bundle()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local IntroAssetCache = require("libs.assets.src.newgame.IntroAssetCache")
  local IntroAssetCompiler = require("romdump.src.digest.newgame.IntroAssetCompiler")
  local romBytes, meta = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(IntroAssetCompiler.compile(oracleFs))
  oracleFs:close()

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "intro.nds",
    format = "nds",
  }, {
    {
      id = "intro-fixture",
      label = "Intro fixture",
      displayName = "Synthetic intro source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "intro-fixture")
  awaitSource(sourceTicket)
  local session = producer:select(profile(runtime, introFamilies(), sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.deepEqual(plan:reference("intro"), { family = "intro", selector = {} },
    "intro reference carries the empty selector")
  local pending, prerequisites = plan:request("intro")
  Assert.isNil(pending, "the root waits for its leaves (no source-plan gate)")
  Assert.isTrue(#prerequisites > 1, "phase one surfaces the intro leaves")

  for _, leafRef in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(leafRef.family), "leaf request for " .. leafRef.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(leafRef).metadata
    Assert.isTrue(metadata ~= nil, "leaf projects its result: " .. leafRef.family)
    Assert.isTrue(plan:adoptResult(leafRef, metadata), "leaf result adopts: " .. leafRef.family)
  end

  local phase2 = assert(plan:request("intro"), "the root finalizes once the leaves are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "intro" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the intro finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the root carries its finalize payload")
  Assert.deepEqual(refSet(finalizeJob.depends), refSet(prerequisites),
    "the root depends only on its leaves")
  awaitReady(session, session:request(phase2, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.equal(cache:read(IntroAssetCache.markerPath()), oracle.marker, "intro marker matches the oracle")
  Assert.deepEqual(cache:loadLua(IntroAssetCache.manifestPath()), oracle.manifest,
    "intro manifest matches the oracle")
  Assert.deepEqual(cache:loadLua(IntroAssetCache.provenancePath()), oracle.dependencies,
    "intro provenance matches the oracle")
  for path, bytes in pairs(oracle.assets) do
    Assert.equal(cache:read(path), bytes, "intro asset bytes match the oracle at " .. path)
  end
  Assert.isTrue(IntroAssetCache.isReady(cache, oracle.marker),
    "published bundle passes the current readiness reader")
  Assert.isFalse(IntroAssetCache.isReady(cache, "stale-marker"), "a stale marker never reads as ready")
  producer:shutdown()
end

function T.production_plan_registers_the_intro_recipe()
  local IntroAssetCache = require("libs.assets.src.newgame.IntroAssetCache")
  local families = introFamilies()
  local root
  local leaves = {}
  for _, family in ipairs(families) do
    if family.name == "intro" then
      root = family
    else
      leaves[family.name] = family
    end
  end
  root = assert(root, "the intro root family is registered")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {}, "intro root reads no source")
  Assert.deepEqual(root.parameters, {}, "intro root carries no frozen parameters")
  Assert.deepEqual(root.outputs, {
    manifest = { kind = "file", path = IntroAssetCache.manifestPath() },
    provenance = { kind = "file", path = IntroAssetCache.provenancePath() },
    marker = { kind = "file", path = IntroAssetCache.markerPath() },
  }, "intro root owns manifest, provenance and marker")
  Assert.isTrue(leaves["intro.gender_male"] ~= nil, "the resdat gender leaves are registered")
  Assert.isTrue(leaves["intro.ball_open"] ~= nil, "the resdat ball leaves are registered")
  Assert.isTrue(leaves["intro.source-facts"] ~= nil, "the source-facts leaf is registered")
end

return { metadata = { capabilities = {} }, tests = T }
