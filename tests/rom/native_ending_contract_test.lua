-- Byte-backed acceptance for the ending family. A synthetic NDS carries
-- every member the League ending oracle consumes: credit-roll screens,
-- dance/cutscene sprite groups (including one blank cell), registration
-- backgrounds and sprite groups, showcase backgrounds, the 494-record
-- picture metadata member with distinct per-species script bytes, a
-- terminating motion program, and distinct picture-height bytes. The Lua
-- recipe leaves plus the emit.bundle root must publish sections, index,
-- provenance, marker and every referenced image deep-equal to
-- EndingAssetCompiler over the same bytes, through EndingAssetCache
-- readiness. The root is two-phase (leaf adoption gates the finalizer)
-- with no source-plan or message-bank gate: bank ids are frozen facts.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local EndingSources = require("romdump.src.config.EndingSources")
local MonSources = require("romdump.src.config.MonSources")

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

-- Cells: cell 0 and 1 carry objects over tiles 0..3; cell 2 is the blank
-- cell (no objects) the choreography marks blank instead of drawing.
local function sharedCellBank()
  return G2dBankFixture.cellBank({
    {
      { x = 0, y = 0, tile = 0, pal = 0 },
      { x = 8, y = 0, tile = 1, pal = 0 },
    },
    {
      { x = -8, y = 8, tile = 2, pal = 1 },
      { x = 8, y = 8, tile = 3, pal = 0 },
      { x = 0, y = 16, tile = 4, pal = 2 },
    },
    {},
  })
end

local function animBank(seqCount, blankSeq)
  local anims = {}
  for seq = 0, seqCount - 1 do
    local frames
    if seq == blankSeq then
      frames = { { cell = 0, duration = 3 }, { cell = 2, duration = 4 }, { cell = 1, duration = 5 + seq } }
    else
      frames = { { cell = 0, duration = 2 + seq }, { cell = 1, duration = 3 + seq } }
    end
    anims[#anims + 1] = { frames = frames, playMode = (seq % 4) + 1 }
  end
  return G2dBankFixture.animBank(anims)
end

local function narc(members, maxMemberId)
  local list = {}
  for memberId = 0, maxMemberId do
    list[memberId + 1] = members[memberId] or "\0"
  end
  local bytes = NarcBuilder.build(list)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function creditsNarc()
  local cfg = EndingSources
  local members = {}
  local seed = 1
  local function put(memberId, bytes)
    members[memberId] = bytes
  end
  put(cfg.CREDIT_SPRITE_RESOURCES.paletteMember, paletteFile(seed))
  seed = seed + 1
  put(cfg.CREDIT_SPRITE_RESOURCES.charMember, charFile(seed))
  seed = seed + 1
  put(cfg.CREDIT_SPRITE_RESOURCES.cellMember, sharedCellBank())
  put(cfg.CREDIT_SPRITE_RESOURCES.animMember, animBank(8, 0))
  put(cfg.BG_PALETTE_MEMBER, paletteFile(50))
  put(cfg.BG_CHAR_MEMBER, charFile(51))
  put(cfg.THE_END_CHAR_MEMBER, charFile(52))
  put(cfg.THE_END_SCREEN_MEMBER, screenFile(53))
  for index, memberId in ipairs(cfg.BG2_SCREEN_MEMBERS) do
    put(memberId, screenFile(60 + index))
  end
  for index, memberId in ipairs(cfg.BG3_SCREEN_MEMBERS) do
    put(memberId, screenFile(70 + index))
  end
  local maxSeqBySprite = {}
  for _, pair in ipairs(cfg.referencedSequences()) do
    if maxSeqBySprite[pair.spriteId] == nil or pair.seqNo > maxSeqBySprite[pair.spriteId] then
      maxSeqBySprite[pair.spriteId] = pair.seqNo
    end
  end
  for spriteId, maxSeq in pairs(maxSeqBySprite) do
    local ids = cfg.CUTSCENE_SPRITE_FILE_IDS[spriteId + 1]
    put(ids.paletteMember, paletteFile(100 + spriteId))
    put(ids.charMember, charFile(100 + spriteId))
    put(ids.cellMember, sharedCellBank())
    put(ids.animMember, animBank(maxSeq + 1, spriteId == 3 and 2 or -1))
  end
  -- Female donors (sprites 5/7) read char/pal of slots 7/6; slot 6 is
  -- referenced, slot 7's own members are written above as sprite 7.
  return narc(members, 191)
end

local function registrationNarc()
  local cfg = EndingSources
  local members = {}
  local function put(memberId, bytes)
    members[memberId] = bytes
  end
  for _, memberId in ipairs(cfg.REGISTRATION_INDIV_SCREENS) do
    put(memberId, screenFile(200 + memberId))
  end
  put(cfg.REGISTRATION_INDIV_CHAR, charFile(203))
  put(cfg.REGISTRATION_INDIV_PALETTE, paletteFile(210))
  for _, memberId in ipairs(cfg.REGISTRATION_WHOLE_SCREENS) do
    put(memberId, screenFile(200 + memberId))
  end
  put(cfg.REGISTRATION_WHOLE_CHAR, charFile(204))
  put(cfg.REGISTRATION_WHOLE_PALETTE, paletteFile(211))
  put(cfg.REGISTRATION_TWINKLE.charMember, charFile(205))
  put(cfg.REGISTRATION_TWINKLE.cellMember, sharedCellBank())
  put(cfg.REGISTRATION_TWINKLE.animMember, animBank(1, -1))
  put(cfg.REGISTRATION_TWINKLE.paletteMember, paletteFile(212))
  return narc(members, 19)
end

local function spriteNarc()
  local cfg = EndingSources
  local members = {}
  members[cfg.REGISTRATION_SHADOW.paletteMember] = paletteFile(220)
  members[cfg.REGISTRATION_SHADOW.charMember] = charFile(221)
  members[cfg.REGISTRATION_SHADOW.cellMember] = sharedCellBank()
  members[cfg.REGISTRATION_SHADOW.animMember] = animBank(1, -1)
  return narc(members, 78)
end

local function trainerNarc()
  local members = {}
  members[0] = charFile(230)
  members[1] = paletteFile(231)
  members[5] = charFile(232)
  members[6] = paletteFile(233)
  return narc(members, 9)
end

local function showcaseNarc()
  local members = {}
  members[0] = screenFile(240)
  members[1] = charFile(241)
  members[2] = paletteFile(242)
  members[3] = screenFile(243)
  members[4] = charFile(244)
  members[5] = paletteFile(245)
  return narc(members, 5)
end

-- 494 records of 89 bytes: every species record carries distinct cry,
-- script and placement bytes per entry so any record/entry mix-up or
-- off-by-one shows in the parity comparison. Program byte 0 and step 0
-- retiring immediately keep the native motion simulation terminating.
local function metadataMember()
  local parts = {}
  local function byte(value)
    return string.char(value % 256)
  end
  for record = 0, 493 do
    for entry = 0, 1 do
      parts[#parts + 1] = byte(record * 3 + entry * 2 + 1) .. byte(0) .. byte(0)
      for step = 0, 9 do
        parts[#parts + 1] = byte(255)
          .. byte((record * 7 + step * 3 + entry) % 251 + 1)
          .. byte((record + step * 5 + entry) % 21 - 10)
          .. byte(0)
      end
    end
    parts[#parts + 1] = byte(record % 17 - 8) .. byte(record % 13 - 6) .. byte(record)
  end
  local member = table.concat(parts)
  Assert.equal(#member, 494 * 89, "synthetic picture metadata carries 494 records")
  return member
end

local function heightEntries()
  local entries = {}
  for speciesId = 1, MonSources.MAX_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil and speciesKey ~= "EGG" and speciesKey ~= "BAD_EGG" and speciesKey ~= "NONE" then
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        for _, gender in ipairs({ "male", "female" }) do
          local symbol, memberId = MonSources.pictureHeightIds(speciesId, gender, 0, form)
          entries[#entries + 1] = { symbol = symbol, memberId = memberId }
        end
      end
    end
  end
  return entries
end

local function heightNarc(symbol)
  local maxMemberId = 0
  for _, entry in ipairs(heightEntries()) do
    if entry.symbol == symbol and entry.memberId > maxMemberId then
      maxMemberId = entry.memberId
    end
  end
  local members = {}
  local salt = symbol == MonSources.PICTURE_HEIGHT_OTHER_NARC and 101 or 3
  for memberId = 0, maxMemberId do
    members[memberId] = string.char((memberId * 11 + salt) % 256)
  end
  return narc(members, maxMemberId)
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
  put({ "a", "2", "6" }, "3", creditsNarc())
  put({ "a", "1", "0" }, "1", registrationNarc())
  put({ "a", "0", "0" }, "8", spriteNarc())
  put({ "a", "0", "5" }, "8", trainerNarc())
  put({ "a", "0", "9" }, "7", showcaseNarc())
  put({ "a", "1", "8" }, "0", narc({ [0] = metadataMember() }, 0))
  put({ "a", "0", "9" }, "0", narc({ [0] = u32(0) }, 0))
  put({ "a", "0", "0" }, "5", heightNarc(MonSources.PICTURE_HEIGHT_NARC))
  put({ "a", "1", "1" }, "7", heightNarc(MonSources.PICTURE_HEIGHT_OTHER_NARC))
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-ending")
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

local function endingFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "ending" or family.name:sub(1, 7) == "ending." then
      families[#families + 1] = family
    end
  end
  Assert.isTrue(#families > 50, "ProductionPlan owns the ending leaves and root")
  return families
end

local function profile(runtime, families, romSha1)
  return {
    versionId = "native-ending-contract",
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
    Assert.isTrue(ticket:status().state ~= "failed", "ending source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "ending source admission settles")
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

local function referencedImagePaths(sections)
  local paths = {}
  local seen = {}
  local function walk(value)
    if type(value) ~= "table" or seen[value] then
      return
    end
    seen[value] = true
    if type(value.path) == "string" then
      paths[value.path] = true
      return
    end
    for _, item in pairs(value) do
      walk(item)
    end
  end
  for _, section in pairs(sections) do
    walk(section)
  end
  return paths
end

function T.ending_recipe_publishes_the_oracle_bundle()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local EndingAssetCache = require("libs.assets.src.ending.EndingAssetCache")
  local EndingAssetCompiler = require("romdump.src.digest.ending.EndingAssetCompiler")
  local romBytes, meta = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(EndingAssetCompiler.compile(oracleFs))
  oracleFs:close()
  -- The blank-cell branch is exercised by construction (dance seq 0).
  Assert.isTrue(
    oracle.sections.credits.danceSequences[0].frames[2].blank == true,
    "oracle marks the empty dance cell blank"
  )
  Assert.isTrue(
    oracle.sections.registration.monTracks.BULBASAUR ~= nil,
    "oracle carries per-species mon tracks"
  )

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "ending.nds",
    format = "nds",
  }, {
    {
      id = "ending-fixture",
      label = "Ending fixture",
      displayName = "Synthetic ending source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "ending-fixture")
  awaitSource(sourceTicket)
  local session = producer:select(profile(runtime, endingFamilies(), sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.deepEqual(plan:reference("ending"), { family = "ending", selector = {} },
    "ending reference carries the empty selector")
  local pending, prerequisites = plan:request("ending")
  Assert.isNil(pending, "the root waits for its leaves (no source-plan gate)")
  Assert.isTrue(#prerequisites > 50, "phase one surfaces the ending leaves")
  local prereqSet = refSet(prerequisites)
  Assert.isNil(prereqSet["source-plan"], "no source-plan prerequisite")
  Assert.isNil(prereqSet["message-bank:180"], "message banks are facts, not adopted gates")

  for _, leafRef in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(leafRef.family), "leaf request for " .. leafRef.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(leafRef).metadata
    Assert.isTrue(metadata ~= nil, "leaf projects its result: " .. leafRef.family)
    Assert.isTrue(plan:adoptResult(leafRef, metadata), "leaf result adopts: " .. leafRef.family)
  end

  local phase2 = assert(plan:request("ending"), "the root finalizes once the leaves are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "ending" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the ending finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the root carries its finalize payload")
  Assert.deepEqual(refSet(finalizeJob.depends), refSet(prerequisites),
    "the root depends only on its leaves")
  awaitReady(session, session:request(phase2, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.equal(cache:read(EndingAssetCache.markerPath()), oracle.marker, "ending marker matches the oracle")
  Assert.deepEqual(cache:loadLua(EndingAssetCache.indexPath()), {
    schema = EndingAssetCache.SCHEMA,
    marker = oracle.marker,
    sections = {
      registration = EndingAssetCache.DIR .. "/registration.lua",
      showcase = EndingAssetCache.DIR .. "/showcase.lua",
      credits = EndingAssetCache.DIR .. "/credits.lua",
    },
    provenance = oracle.provenance,
  }, "ending index matches the oracle")
  for _, name in ipairs({ "registration", "showcase", "credits" }) do
    Assert.deepEqual(cache:loadLua(EndingAssetCache.DIR .. "/" .. name .. ".lua"), oracle.sections[name],
      "ending " .. name .. " section matches the oracle")
  end
  for path, image in pairs(oracle.images) do
    Assert.equal(cache:read(path), image.data, "ending image bytes match the oracle at " .. path)
  end
  Assert.deepEqual(referencedImagePaths({
    registration = cache:loadLua(EndingAssetCache.DIR .. "/registration.lua"),
    showcase = cache:loadLua(EndingAssetCache.DIR .. "/showcase.lua"),
    credits = cache:loadLua(EndingAssetCache.DIR .. "/credits.lua"),
  }), referencedImagePaths(oracle.sections), "production references exactly the oracle images")
  Assert.isTrue(EndingAssetCache.isReady(cache, oracle.marker),
    "published bundle passes the current readiness reader")
  Assert.isFalse(EndingAssetCache.isReady(cache, "stale-marker"), "a stale marker never reads as ready")
  producer:shutdown()
end

function T.production_plan_registers_the_ending_recipe()
  local EndingAssetCache = require("libs.assets.src.ending.EndingAssetCache")
  local families = endingFamilies()
  local root
  local leaves = {}
  for _, family in ipairs(families) do
    if family.name == "ending" then
      root = family
    else
      leaves[family.name] = family
    end
  end
  root = assert(root, "the ending root family is registered")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {}, "ending root reads no source")
  Assert.deepEqual(root.parameters, {}, "ending root carries no frozen parameters")
  Assert.deepEqual(root.outputs, {
    registration = { kind = "file", path = EndingAssetCache.DIR .. "/registration.lua" },
    showcase = { kind = "file", path = EndingAssetCache.DIR .. "/showcase.lua" },
    credits = { kind = "file", path = EndingAssetCache.DIR .. "/credits.lua" },
    index = { kind = "file", path = EndingAssetCache.indexPath() },
    marker = { kind = "file", path = EndingAssetCache.markerPath() },
  }, "ending root owns sections, index and marker")
  Assert.isTrue(leaves["ending.mon-tracks"] ~= nil, "the mon-tracks leaf is registered")
  Assert.isTrue(leaves["ending.heights-0"] ~= nil, "the heights facts leaf is registered")
  Assert.isTrue(leaves["ending.dance-0"] ~= nil, "the dance leaves are registered")
  Assert.isTrue(leaves["ending.player-ethan"] ~= nil, "the registration player leaves are registered")
end

return { metadata = { capabilities = {} }, tests = T }
