-- Byte-backed acceptance for the items + pokemon-care catalog operations.
--
-- Each scenario builds one synthetic cartridge containing every source member
-- the two Lua catalog oracles consume, runs the Lua oracle over that same
-- cartridge, requests the closed native operation over the identical bytes,
-- and proves the committed catalog is deep-equal to the oracle while the
-- current cache reader/schema accepts it. No commercial bytes are used.
--
-- Slice scope: the items catalog, the native pokemon-care catalog, and the
-- hatch/trade/reminder presentations as Lua recipes over generic
-- operations with the emit.bundle family finalizer (one family marker).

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

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function g2dBlock(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end

local function g2dContainer(magic, parts)
  local body = table.concat(parts)
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #body) .. u16(0x10) .. u16(#parts) .. body
end

local function charFile(tileCount, depth)
  depth = depth or 3
  local tileBytes = depth == 3 and 32 or 64
  local tiles = {}
  -- 8bpp tile values stay inside the placed-palette coverage the trade
  -- affine loads publish (48 entries), so the oracle rasterizes them.
  local modulus = depth == 4 and 48 or 256
  for index = 1, tileCount * tileBytes do
    tiles[#tiles + 1] = string.char((index * 7) % modulus)
  end
  return g2dContainer("RGCN", {
    g2dBlock(
      "CHAR",
      u16(8) .. u16(0x20) .. u32(depth) .. u16(0) .. u16(0) .. u32(0) .. u32(tileCount * tileBytes) .. u32(0x18)
        .. table.concat(tiles)
    ),
  })
end

-- Depth-4 palettes carry a zero advisory byte count (the retail
-- trade-backdrop form); depth-3 palettes carry their byte count.
local function paletteFile(colorCount, depth)
  depth = depth or 3
  local colors = {}
  for slot = 0, colorCount - 1 do
    colors[#colors + 1] = u16((slot * 733 + 41) % 0x8000)
  end
  colors = table.concat(colors)
  local byteCount = depth == 4 and 0 or #colors
  local payload = "TTLP" .. u32(24 + #colors) .. u32(depth) .. u32(0) .. u32(byteCount) .. u32(16) .. colors
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #payload) .. u16(0x10) .. u16(1) .. payload
end

local function screenFile(width, height, palette)
  local count = (width / 8) * (height / 8)
  local entries = {}
  local word = (palette or 0) * 4096
  for _ = 1, count do
    entries[#entries + 1] = u16(word)
  end
  return g2dContainer("RCSN", {
    g2dBlock("SCRN", u16(width) .. u16(height) .. u32(0) .. u32(count * 2) .. table.concat(entries)),
  })
end

local function affineScreenFile(width, height)
  local count = (width / 8) * (height / 8)
  return g2dContainer("RCSN", {
    g2dBlock("SCRN", u16(width) .. u16(height) .. u32(0) .. u32(count) .. string.rep("\0", count)),
  })
end

-- Distinct printable text per message using the charmap A-Z run
-- (0x012B..0x0144): message i spells two letters derived from i.
local function messageCodes(i)
  return { 0x012B + (i % 26), 0x012B + (math.floor(i / 26) % 26), EOS }
end

local function textBank(count)
  local messages = {}
  for i = 0, count - 1 do
    messages[i + 1] = messageCodes(i)
  end
  return messages
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-items-care-contract",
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

local function awaitReady(session, ticket, timeoutSeconds)
  local deadline = love.timer.getTime() + (timeoutSeconds or 15)
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "ready", "native operation must publish its requested outputs: " ..
        tostring(observation.error and observation.error.message or observation.error))
      return
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native operation must settle")
    love.timer.sleep(0.001)
  end
end

local function admitBytes(runtime, romBytes, gameCode)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "items-care.nds", format = "nds",
  }, {{
    id = "items-care-fixture", label = "Items care fixture",
    displayName = "Byte-backed items/care source", sha1 = sha1,
    gameCode = gameCode, expectedSize = #romBytes,
  }}, "items-care-fixture")
  local deadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "byte-backed source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "byte-backed source admission settles")
    love.timer.sleep(0.001)
  end
  return producer, sourceTicket, sha1
end

local function keyRows(source)
  local ids = {}
  for nativeId in pairs(source) do
    if type(nativeId) == "number" then
      ids[#ids + 1] = nativeId
    end
  end
  table.sort(ids)
  local rows = {}
  for _, nativeId in ipairs(ids) do
    local value = source[nativeId]
    rows[#rows + 1] = { nativeId = nativeId, key = type(value) == "table" and value.move or value }
  end
  return rows
end

local function charmapRecords()
  local charmap = require("romdump.src.catalog.hgss.charmap")
  local glyphs = {}
  for code, text in pairs(charmap.glyphs) do
    glyphs[#glyphs + 1] = { code = code, text = text }
  end
  table.sort(glyphs, function(a, b)
    return a.code < b.code
  end)
  local controls = {}
  for code, name in pairs(charmap.controlNames) do
    controls[#controls + 1] = { code = code, name = name }
  end
  table.sort(controls, function(a, b)
    return a.code < b.code
  end)
  return glyphs, controls
end

-- One 34-byte item_data row. Pockets follow the oracle cross-checks:
-- TM/HM identities ride tmhm(3), berries ride berries(4), mail rides
-- mail(5), everything else rides items(0).
local function itemRow(nativeId)
  local ItemSources = require("romdump.src.config.ItemSources")
  local pocket = 0
  if nativeId >= ItemSources.FIRST_TM and nativeId <= ItemSources.LAST_HM then
    pocket = 3
  elseif nativeId >= ItemSources.FIRST_BERRY and nativeId <= ItemSources.LAST_BERRY then
    pocket = 4
  elseif nativeId >= ItemSources.FIRST_MAIL and nativeId <= ItemSources.LAST_MAIL then
    pocket = 5
  end
  local word = pocket * (2 ^ ItemSources.ITEM_DATA_FIELD_POCKET_SHIFT)
  return u16(nativeId % 1000)
    .. string.char(0, 0, 0, 0, 0, 0)
    .. u16(word)
    .. string.char(0, 0, 0, 0)
    .. string.rep("\0", 20)
end

local function itemDataMembers()
  local ItemSources = require("romdump.src.config.ItemSources")
  local byMember = {}
  for nativeId = 0, 536 do
    byMember[ItemSources.itemDataMember(nativeId)] = itemRow(nativeId)
  end
  local members = {}
  for memberId = 0, 513 do
    members[memberId + 1] = assert(byMember[memberId], "item_data member " .. memberId .. " is covered")
  end
  return members
end

-- Native NARC byte-order convention (bytes FF FE at offset 4, matching the
-- native cartridge parser): the Lua oracle ignores the byte-order field, so
-- the same patched bytes serve both paths, mirroring mon_job_reuse_test.
local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function itemDataBytes()
  return nativeNarc(NarcBuilder.build(itemDataMembers()))
end

local GLYPH_A, GLYPH_B = 0x012B, 0x012C
local STRVAR_1 = 0x0100

local function substitutedMessage(buffer, field)
  return { GLYPH_A, 0xFFFE, STRVAR_1 + field, 1, buffer, GLYPH_B, EOS }
end

local function messageBytes()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local members = {}
  for memberId = 0, 2999 do
    members[memberId + 1] = FieldMessageBank.encodeForTests({ { EOS } }, memberId)
  end
  local extra = { [221] = 537, [222] = 537, [223] = 537, [224] = 537, [226] = 8, [251] = 64, [200] = 26 }
  for memberId, count in pairs(extra) do
    members[memberId + 1] = FieldMessageBank.encodeForTests(textBank(count), memberId)
  end
  -- Hatch bank 187: species substitution (field 0) on the first two lines.
  members[187 + 1] = FieldMessageBank.encodeForTests({
    substitutedMessage(0, 0),
    substitutedMessage(1, 0),
    { GLYPH_A, GLYPH_B, EOS },
    { GLYPH_B, GLYPH_A, EOS },
  }, 187)
  -- Trade sequence bank 179: sent / received nickname and player buffers.
  members[179 + 1] = FieldMessageBank.encodeForTests({
    substitutedMessage(0, 0),
    substitutedMessage(0, 0),
    substitutedMessage(1, 0),
    substitutedMessage(2, 3),
  }, 179)
  -- Reminder bank 747: mon (0x0101) and move (0x0106) substitutions, one
  -- empty line the presentation skips, plain lines elsewhere.
  local reminder = {}
  for messageId = 0, 39 do
    reminder[messageId + 1] = { GLYPH_A, GLYPH_B, EOS }
  end
  reminder[0 + 1] = { GLYPH_A, 0xFFFE, 0x0101, 0, GLYPH_B, EOS }
  reminder[1 + 1] = { GLYPH_A, 0xFFFE, 0x0106, 0, GLYPH_B, EOS }
  reminder[38 + 1] = { EOS }
  members[747 + 1] = FieldMessageBank.encodeForTests(reminder, 747)
  return nativeNarc(NarcBuilder.build(members))
end

local function spriteMembers(cellCount, sequenceFrames)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cells = {}
  for cellIndex = 1, cellCount do
    cells[cellIndex] = { { x = 0, y = 0, tile = 0, pal = 0 } }
  end
  local anims = {}
  for _, frames in ipairs(sequenceFrames) do
    anims[#anims + 1] = { frames = frames, playMode = 1 }
  end
  return G2dBankFixture.cellBank(cells), G2dBankFixture.animBank(anims)
end

local function hatchArtBytes()
  local members = {}
  for memberId = 0, 10 do
    members[memberId + 1] = "\0"
  end
  members[0 + 1] = charFile(64)
  members[1 + 1] = screenFile(256, 192, 0)
  local eggCells, eggAnims = spriteMembers(1, { { { cell = 0, duration = 2 }, { cell = 0, duration = 3 } } })
  members[2 + 1] = eggAnims
  members[3 + 1] = eggCells
  members[4 + 1] = charFile(16)
  local barCells, barAnims = spriteMembers(1, { { { cell = 0, duration = 4 } } })
  members[5 + 1] = barAnims
  members[6 + 1] = barCells
  members[7 + 1] = charFile(16)
  members[8 + 1] = paletteFile(16)
  members[9 + 1] = paletteFile(16)
  members[10 + 1] = paletteFile(16)
  return nativeNarc(NarcBuilder.build(members))
end

local function hatchParticlesBytes()
  local SplMemberFixture = require("tests.support.SplMemberFixture")
  return nativeNarc(NarcBuilder.build({
    SplMemberFixture.member(1, 1),
    SplMemberFixture.member(1, 1),
  }))
end

local function tradeArtBytes()
  local NsbmdFixture = require("tests.support.NsbmdFixture")
  local Tex0Fixture = require("tests.support.Tex0Fixture")
  local members = {}
  for memberId = 0, 27 do
    members[memberId + 1] = "\0"
  end
  members[0 + 1] = affineScreenFile(256, 256)
  members[1 + 1] = affineScreenFile(256, 256)
  members[2 + 1] = charFile(64, 4)
  members[3 + 1] = paletteFile(256, 4)
  members[4 + 1] = screenFile(256, 192, 0)
  members[5 + 1] = charFile(16, 4)
  members[6 + 1] = paletteFile(256, 4)
  local effectCells, effectAnims = spriteMembers(2, {
    { { cell = 0, duration = 2 }, { cell = 1, duration = 5 } },
    { { cell = 0, duration = 3 } },
    { { cell = 0, duration = 3 } },
    { { cell = 0, duration = 3 } },
  })
  -- Cell 1 carries no objects: sequence 0's second frame is blank.
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  effectCells = G2dBankFixture.cellBank({ { { x = 0, y = 0, tile = 0, pal = 0 } }, {} })
  members[7 + 1] = effectCells
  members[8 + 1] = effectAnims
  members[9 + 1] = charFile(16)
  members[10 + 1] = paletteFile(16)
  members[15 + 1] = screenFile(256, 192, 0)
  members[16 + 1] = charFile(16)
  members[17 + 1] = paletteFile(256)
  members[18 + 1] = screenFile(256, 192, 0)
  members[19 + 1] = charFile(16)
  members[20 + 1] = paletteFile(16)
  members[21 + 1] = screenFile(256, 192, 0)
  members[22 + 1] = charFile(16)
  members[23 + 1] = paletteFile(256)
  members[27 + 1] = NsbmdFixture.build({
    modelName = "trade_balloon",
    textureName = "tex0",
    paletteName = "pal0",
    origWidth = 8,
    origHeight = 8,
    embeddedTex0 = Tex0Fixture.block({ textures = { "tex0" }, palettes = { "pal0" } }),
  })
  return nativeNarc(NarcBuilder.build(members))
end

local function reminderArtBytes()
  local members = {}
  for memberId = 0, 4 do
    members[memberId + 1] = "\0"
  end
  members[0 + 1] = paletteFile(16)
  members[1 + 1] = charFile(64)
  members[2 + 1] = screenFile(256, 192, 0)
  members[3 + 1] = screenFile(256, 192, 0)
  members[4 + 1] = screenFile(256, 192, 0)
  return nativeNarc(NarcBuilder.build(members))
end

local function pictureHeightBytes(count, marks)
  local members = {}
  for memberId = 0, count - 1 do
    members[memberId + 1] = ""
  end
  for memberId, byte in pairs(marks or {}) do
    members[memberId + 1] = string.char(byte)
  end
  return nativeNarc(NarcBuilder.build(members))
end

local function eggSpeciesBytes()
  local PokemonCareSources = require("romdump.src.config.PokemonCareSources")
  local parts = {}
  for speciesId = 0, PokemonCareSources.eggSpeciesSource.lastSpecies + 1 do
    local egg = speciesId
    if speciesId == 0 or speciesId > PokemonCareSources.eggSpeciesSource.lastSpecies then
      egg = 1
    end
    parts[#parts + 1] = u16(egg)
  end
  return table.concat(parts)
end

local function eggMoveBytes()
  local PokemonCareSources = require("romdump.src.config.PokemonCareSources")
  return nativeNarc(NarcBuilder.build({ u16(PokemonCareSources.eggMoveSource.headerBase + 25) .. u16(1) }))
end

-- One 84-byte NPC trade row: valid species/item/language columns with
-- zeroed IV/contest/personality/OT columns.
local function tradeMember()
  local MonSources = require("romdump.src.config.MonSources")
  local ItemSources = require("romdump.src.config.ItemSources")
  local speciesIds, itemIds = {}, {}
  for nativeId, key in pairs(MonSources.speciesKeys) do
    speciesIds[key] = nativeId
  end
  for nativeId, key in pairs(ItemSources.itemKeys) do
    itemIds[key] = nativeId
  end
  local columns = {
    [0] = assert(speciesIds.ONIX), [1] = 0, [2] = 0, [3] = 0, [4] = 0, [5] = 0,
    [6] = 0, [7] = 0, [8] = 0, [9] = 0, [10] = 0, [11] = 0, [12] = 0,
    [13] = 0, [14] = 0, [15] = assert(itemIds.PERSIM_BERRY), [16] = 0,
    [17] = 0, [18] = 2, [19] = assert(speciesIds.BELLSPROUT), [20] = 0,
  }
  local parts = {}
  for i = 0, 20 do
    parts[#parts + 1] = u32(columns[i])
  end
  return table.concat(parts)
end

local function tradeBytes()
  local PokemonCareSources = require("romdump.src.config.PokemonCareSources")
  local trades = {}
  for _ = 1, PokemonCareSources.tradeTable.count do
    trades[#trades + 1] = tradeMember()
  end
  return nativeNarc(NarcBuilder.build(trades))
end

local function tutorBytes()
  local PokemonCareSources = require("romdump.src.config.PokemonCareSources")
  return string.rep(
    "\0",
    (PokemonCareSources.tutorLearnsets.speciesCount - 2) * PokemonCareSources.tutorLearnsets.entrySize
  )
end

local function fixtureNdsBytes()
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local PokemonCareSources = require("romdump.src.config.PokemonCareSources")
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
  insertFile(tree, HgssArchives.resolve("item_data", "heartgold").path, itemDataBytes())
  insertFile(tree, HgssArchives.resolve("messages", "heartgold").path, messageBytes())
  insertFile(tree, PokemonCareSources.eggSpeciesSource.path, eggSpeciesBytes())
  insertFile(tree, PokemonCareSources.eggMoveSource.path, eggMoveBytes())
  insertFile(tree, PokemonCareSources.tradeTable.path, tradeBytes())
  insertFile(tree, PokemonCareSources.tutorLearnsets.path, tutorBytes())
  insertFile(tree, PokemonCareSources.hatchArt.path, hatchArtBytes())
  insertFile(tree, PokemonCareSources.hatchParticles.path, hatchParticlesBytes())
  insertFile(tree, PokemonCareSources.tradeArt.path, tradeArtBytes())
  insertFile(tree, PokemonCareSources.relearnerArt.path, reminderArtBytes())
  local MonSources = require("romdump.src.config.MonSources")
  insertFile(
    tree,
    HgssArchives.resolve(MonSources.PICTURE_HEIGHT_NARC, "heartgold").path,
    pictureHeightBytes(1976, { [7] = 7, [10] = 9 }))
  insertFile(
    tree,
    HgssArchives.resolve(MonSources.PICTURE_HEIGHT_OTHER_NARC, "heartgold").path,
    pictureHeightBytes(512, { [0] = 4 }))
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-items-care")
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

local function itemsFamily()
  local ItemCache = require("libs.assets.src.ItemCache")
  local ItemSources = require("romdump.src.config.ItemSources")
  local ItemAssetSchema = require("libs.assets.src.ItemAssetSchema")
  local BattleSources = require("romdump.src.config.BattleSources")
  local glyphs, controls = charmapRecords()
  local MonSources = require("romdump.src.config.MonSources")
  local machineMoves = {}
  for index = 0, 99 do
    local row = ItemSources.machineMoves[index]
    machineMoves[#machineMoves + 1] = { index = index, move = row.move, nativeId = row.nativeId }
  end
  local ballIds = {}
  for nativeId in pairs(ItemSources.ballItemIds) do
    ballIds[#ballIds + 1] = nativeId
  end
  table.sort(ballIds)
  local heldBindings = {}
  for itemKey, binding in pairs(BattleSources.heldItemBindings) do
    heldBindings[#heldBindings + 1] = { itemKey = itemKey, class = binding.key, nativeId = binding.params.nativeId }
  end
  table.sort(heldBindings, function(a, b)
    return a.itemKey < b.itemKey
  end)
  local moods = {}
  for key, mood in pairs(ItemSources.PARTY_MOOD_BY_KEY) do
    moods[#moods + 1] = { key = key, mood = mood }
  end
  table.sort(moods, function(a, b)
    return a.key < b.key
  end)
  local formChangeKeys = {}
  for key in pairs(ItemSources.PARTY_FORM_CHANGE_KEYS) do
    formChangeKeys[#formChangeKeys + 1] = key
  end
  table.sort(formChangeKeys)
  local pocketKeys = {}
  for pocketId = 0, 7 do
    pocketKeys[#pocketKeys + 1] = { id = pocketId, key = ItemSources.pocketKeys[pocketId] }
  end
  local dataMembers = {}
  for nativeId = 0, 536 do
    dataMembers[#dataMembers + 1] = { nativeId = nativeId, member = ItemSources.itemDataMember(nativeId) }
  end
  local pocketSpecs = {}
  for key, pocket in pairs(ItemAssetSchema.POCKETS) do
    pocketSpecs[#pocketSpecs + 1] = {
      key = key, nativeId = pocket.nativeId, capacity = pocket.capacity,
      maxQuantity = pocket.maxQuantity, ordering = pocket.ordering,
    }
  end
  table.sort(pocketSpecs, function(a, b)
    return a.nativeId < b.nativeId
  end)
  return {
    name = "items",
    operation = "hgss.items",
    sources = {
      itemData = { kind = "bytes", data = itemDataBytes() },
      messages = { kind = "bytes", data = messageBytes() },
    },
    parameters = {
      versionId = "heartgold",
      language = assert(ItemSources.versionLanguages["heartgold"]),
      messageBanks = ItemSources.messageBanks,
      messageCounts = ItemSources.messageCounts,
      pocketKeys = pocketKeys,
      machineRange = {
        firstTm = ItemSources.FIRST_TM, lastTm = ItemSources.LAST_TM,
        firstHm = ItemSources.FIRST_HM, lastHm = ItemSources.LAST_HM,
      },
      berryRange = { first = ItemSources.FIRST_BERRY, last = ItemSources.LAST_BERRY },
      mailRange = { first = ItemSources.FIRST_MAIL, last = ItemSources.LAST_MAIL },
      holdEffects = {
        friendshipUp = ItemSources.HOLD_EFFECT_FRIENDSHIP_UP,
        moneyUp = ItemSources.HOLD_EFFECT_MONEY_UP,
        noEvolve = ItemSources.HOLD_EFFECT_NO_EVOLVE,
      },
      fullRestoreId = ItemSources.FULL_RESTORE_ID,
      griseousOrbId = ItemSources.GRISEOUS_ORB_ID,
      plateRange = { first = ItemSources.FIRST_PLATE, last = ItemSources.LAST_PLATE },
      machineMoves = machineMoves,
      ballIds = ballIds,
      itemKeys = keyRows(ItemSources.itemKeys),
      typeKeys = keyRows(MonSources.typeKeys),
      heldBindings = heldBindings,
      moodByKey = moods,
      formChangeKeys = formChangeKeys,
      pocketSpecs = pocketSpecs,
      dataMembers = dataMembers,
      restoreSentinels = {
        hpAll = ItemSources.HP_RESTORE_ALL, hpHalf = ItemSources.HP_RESTORE_HALF,
        hpQuarter = ItemSources.HP_RESTORE_QTR, ppAll = ItemSources.PP_RESTORE_ALL,
      },
      bitfield = {
        offset = ItemSources.ITEM_DATA_BITFIELD_OFFSET,
        preventTossBit = ItemSources.ITEM_DATA_PREVENT_TOSS_BIT,
        selectableBit = ItemSources.ITEM_DATA_SELECTABLE_BIT,
        fieldPocketShift = ItemSources.ITEM_DATA_FIELD_POCKET_SHIFT,
        fieldPocketMask = ItemSources.ITEM_DATA_FIELD_POCKET_MASK,
        battlePocketShift = ItemSources.ITEM_DATA_BATTLE_POCKET_SHIFT,
        battlePocketMask = ItemSources.ITEM_DATA_BATTLE_POCKET_MASK,
      },
      layout = {
        size = ItemSources.ITEM_DATA_SIZE,
        holdEffectOffset = ItemSources.ITEM_DATA_HOLD_EFFECT_OFFSET,
        battleUseFuncOffset = ItemSources.ITEM_DATA_BATTLE_USE_FUNC_OFFSET,
        partyUseOffset = ItemSources.ITEM_DATA_PARTY_USE_OFFSET,
        partyParamOffset = ItemSources.ITEM_DATA_PARTY_PARAM_OFFSET,
      },
      charmap = {
        version = require("romdump.src.config.FieldMessages").charmapVersion,
        glyphs = glyphs,
        controlNames = controls,
      },
      provenanceRepo = ItemSources.provenance.repo,
    },
    outputs = {
      catalog = { kind = "file", path = ItemCache.catalogPath() },
      provenance = { kind = "file", path = ItemCache.provenancePath() },
    },
    size = "normal",
  }
end

local function careFamily()
  local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
  local PokemonCareSources = require("romdump.src.config.PokemonCareSources")
  local MonSources = require("romdump.src.config.MonSources")
  local ItemSources = require("romdump.src.config.ItemSources")
  local glyphs, controls = charmapRecords()
  local formMembers = {}
  for speciesId = PokemonCareSources.tutorLearnsets.firstSpecies,
    PokemonCareSources.tutorLearnsets.lastSpecies do
    if MonSources.speciesKeys[speciesId] ~= nil then
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        formMembers[#formMembers + 1] = {
          speciesId = speciesId, form = form,
          member = MonSources.resolvePersonalMember(speciesId, form),
        }
      end
    end
  end
  table.sort(formMembers, function(a, b)
    if a.speciesId ~= b.speciesId then
      return a.speciesId < b.speciesId
    end
    return a.form < b.form
  end)
  local languages = {}
  for id, name in pairs(PokemonCareSources.tradeLanguages) do
    languages[#languages + 1] = { id = id, name = name }
  end
  table.sort(languages, function(a, b)
    return a.id < b.id
  end)
  local npcNames = {}
  for _, name in pairs(PokemonCareSources.tutorNpcNames) do
    npcNames[#npcNames + 1] = name
  end
  table.sort(npcNames)
  return {
    name = "pokemon-care.catalog",
    operation = "hgss.pokemon_care",
    sources = {
      eggSpecies = { kind = "bytes", data = eggSpeciesBytes() },
      eggMoves = { kind = "bytes", data = eggMoveBytes() },
      trades = { kind = "bytes", data = tradeBytes() },
      messages = { kind = "bytes", data = messageBytes() },
      tutorLearnsets = { kind = "bytes", data = tutorBytes() },
    },
    parameters = {
      eggSpecies = {
        entrySize = PokemonCareSources.eggSpeciesSource.entrySize,
        firstSpecies = PokemonCareSources.eggSpeciesSource.firstSpecies,
        lastSpecies = PokemonCareSources.eggSpeciesSource.lastSpecies,
      },
      eggMoves = {
        memberId = PokemonCareSources.eggMoveSource.memberId,
        headerBase = PokemonCareSources.eggMoveSource.headerBase,
        scanLimit = PokemonCareSources.eggMoveSource.scanLimit,
        maxMoves = PokemonCareSources.eggMoveSource.maxMoves,
      },
      tradeTable = {
        count = PokemonCareSources.tradeTable.count,
        entrySize = PokemonCareSources.tradeTable.entrySize,
      },
      tradeMessages = {
        memberId = PokemonCareSources.tradeMessages.memberId,
        otNameOffset = PokemonCareSources.tradeMessages.otNameOffset,
      },
      tutorMoves = PokemonCareSources.tutorMoves,
      tutorNpcNames = npcNames,
      tutorLearnsets = {
        entrySize = PokemonCareSources.tutorLearnsets.entrySize,
        speciesCount = PokemonCareSources.tutorLearnsets.speciesCount,
        firstSpecies = PokemonCareSources.tutorLearnsets.firstSpecies,
        lastSpecies = PokemonCareSources.tutorLearnsets.lastSpecies,
        eggSpecies = PokemonCareSources.tutorLearnsets.eggSpecies,
        badEggSpecies = PokemonCareSources.tutorLearnsets.badEggSpecies,
        lastFormSpecies = PokemonCareSources.tutorLearnsets.lastFormSpecies,
      },
      tradeLanguages = languages,
      incenseRows = PokemonCareSources.incenseRows,
      speciesKeys = keyRows(MonSources.speciesKeys),
      moveKeys = keyRows(MonSources.moveKeys),
      itemKeys = keyRows(ItemSources.itemKeys),
      formMembers = formMembers,
      charmap = {
        version = require("romdump.src.config.FieldMessages").charmapVersion,
        glyphs = glyphs,
        controlNames = controls,
      },
    },
    outputs = {
      catalog = { kind = "file", path = PokemonCareCache.catalogPath() },
    },
    size = "normal",
  }
end

function T.production_plan_registers_items_and_care_catalog_recipes()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local ItemCache = require("libs.assets.src.ItemCache")
  local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local items = assert(byName["items"], "ProductionPlan owns the items family")
  Assert.equal(items.operation, "hgss.items")
  Assert.equal(items.outputs.catalog.path, ItemCache.catalogPath())
  Assert.equal(items.outputs.provenance.path, ItemCache.provenancePath())
  local distinct = 0
  for _ in pairs(byName) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, #profileData.families, "family names are unique")
  local care = assert(byName["pokemon-care"], "ProductionPlan owns the pokemon-care family")
  Assert.equal(care.operation, "emit.bundle")
  Assert.equal(care.outputs.hatch.path, PokemonCareCache.hatchManifestPath())
  Assert.equal(care.outputs.trade.path, PokemonCareCache.tradeManifestPath())
  Assert.equal(care.outputs.reminder.path, PokemonCareCache.reminderManifestPath())
  Assert.equal(care.outputs.marker.path, PokemonCareCache.markerPath())
  local catalogLeaf = assert(byName["pokemon-care.catalog"], "the catalog stays a native leaf")
  Assert.equal(catalogLeaf.operation, "hgss.pokemon_care")
  Assert.equal(catalogLeaf.outputs.catalog.path, PokemonCareCache.catalogPath())
  local leaves = {
    ["pokemon-care.hatch-background"] = "nitro.g2d.screen",
    ["pokemon-care.hatch-egg"] = "nitro.g2d.animation",
    ["pokemon-care.hatch-particles-egg"] = "nitro.spl.particles",
    ["pokemon-care.hatch-messages"] = "hgss.message_entries",
    ["pokemon-care.trade-depart-1-day"] = "nitro.g2d.screen",
    ["pokemon-care.trade-balloon"] = "nitro.g3d.model",
    ["pokemon-care.trade-messages"] = "hgss.message_entries",
    ["pokemon-care.heights-0"] = "hgss.source_facts",
    ["pokemon-care.reminder-main"] = "nitro.g2d.screen",
    ["pokemon-care.reminder-messages"] = "hgss.message_entries",
  }
  for name, operation in pairs(leaves) do
    local leaf = assert(byName[name], "care leaf is registered: " .. name)
    Assert.equal(leaf.operation, operation, "care leaf operation: " .. name)
  end
  local plan = ProductionPlan.create("heartgold")
  local pending, prerequisites = plan:request("pokemon-care")
  Assert.isNil(pending, "pokemon-care waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["pokemon-care.catalog"], "phase one surfaces the catalog leaf")
  Assert.isTrue(prerequisiteFamilies["pokemon-care.hatch-background"], "phase one surfaces presentation leaves")
  Assert.isTrue(prerequisiteFamilies["pokemon-care.heights-0"], "phase one surfaces the height values leaves")
end

function T.items_catalog_matches_the_lua_oracle_and_current_reader()
  local runtime = require("portemon.runtime")
  local ItemCache = require("libs.assets.src.ItemCache")
  local ItemAssetSchema = require("libs.assets.src.ItemAssetSchema")
  local ItemCatalogCompiler = require("romdump.src.digest.items.ItemCatalogCompiler")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(ItemCatalogCompiler.compileCatalog(oracleFs, { versionId = "heartgold" }))
  Assert.isTrue(ItemAssetSchema.isValidCatalog(oracle), "the Lua oracle catalog passes the shared schema")
  oracleFs:close()

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local family = itemsFamily()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  awaitReady(session, session:request({ roots = { reference("items") }, jobs = { requestJob("items") } }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(ItemCache.catalogPath()), "native items operation publishes catalog bytes")
  Assert.deepEqual(emitted, oracle, "native items catalog matches the Lua ItemCatalogCompiler oracle")
  Assert.isTrue(ItemAssetSchema.isValidCatalog(emitted), "the current ItemAssetSchema accepts the native catalog")
  Assert.deepEqual(cache:loadLua(ItemCache.provenancePath()), {
    schema = "g4-item-provenance-v1",
    source = { repo = "retail ROM" },
    rom = { version = "heartgold", sha1 = sha1 },
  }, "native items provenance matches the current owner")
  producer:shutdown()
end

function T.pokemon_care_catalog_matches_the_lua_oracle_and_current_reader()
  local runtime = require("portemon.runtime")
  local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
  local PokemonCareAssetSchema = require("libs.assets.src.PokemonCareAssetSchema")
  local PokemonCareCatalogCompiler = require("romdump.src.digest.mons.PokemonCareCatalogCompiler")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(PokemonCareCatalogCompiler.compile(oracleFs))
  Assert.isTrue(PokemonCareAssetSchema.isValidCatalog(oracle), "the Lua oracle care catalog passes the shared schema")
  oracleFs:close()

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local family = careFamily()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  awaitReady(
    session,
    session:request(
      { roots = { reference("pokemon-care.catalog") }, jobs = { requestJob("pokemon-care.catalog") } },
      "required")
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted =
    assert(cache:loadLua(PokemonCareCache.catalogPath()), "native care operation publishes catalog bytes")
  Assert.deepEqual(emitted, oracle, "native care catalog matches the Lua PokemonCareCatalogCompiler oracle")
  local projection = assert(
    session:lookup(reference("pokemon-care.catalog")).metadata,
    "the catalog leaf projects its table for the marker finalizer")
  Assert.deepEqual(projection.catalog, oracle, "the catalog projection matches the oracle table")
  Assert.isTrue(
    PokemonCareAssetSchema.isValidCatalog(emitted),
    "the current PokemonCareAssetSchema accepts the native catalog"
  )
  producer:shutdown()
end

local function careRecipeFamilies()
  local Items = require("romdump.src.build.recipes.Items")
  local families = {}
  for _, family in ipairs(Items.families({ id = "heartgold" })) do
    if family.name == "pokemon-care" or family.name:sub(1, 13) == "pokemon-care." then
      families[#families + 1] = family
    end
  end
  assert(#families > 10, "care recipe leaves are missing")
  return families
end

function T.pokemon_care_presentations_match_the_lua_oracles_and_family_marker()
  local runtime = require("portemon.runtime")
  local Hashing = require("romdump.src.digest.Hashing")
  local LuaWriter = require("libs.codec.src.LuaWriter")
  local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
  local PokemonCareAssetCompiler = require("romdump.src.digest.ui.PokemonCareAssetCompiler")
  local PokemonCareCatalogCompiler = require("romdump.src.digest.mons.PokemonCareCatalogCompiler")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracleCatalog = assert(PokemonCareCatalogCompiler.compile(oracleFs))
  local oracleHatch = assert(PokemonCareAssetCompiler.compileHatch(oracleFs))
  local oracleTrade = assert(PokemonCareAssetCompiler.compileTrade(oracleFs))
  local oracleReminder = assert(PokemonCareAssetCompiler.compileReminder(oracleFs))
  local oracleMarker = PokemonCareCache.marker(sha1, Hashing.hashLua({
    catalog = oracleCatalog,
    hatch = oracleHatch.manifest,
    trade = oracleTrade.manifest,
    reminder = oracleReminder.manifest,
  }))
  -- Catalog magnitude evidence for the marker projection bound: the
  -- fixture catalog walks every species, so its encoded size is
  -- representative of the retail catalog the projection carries.
  local catalogKeys = 0
  for _ in pairs(oracleCatalog) do
    catalogKeys = catalogKeys + 1
  end
  Assert.isTrue(catalogKeys > 0, "the oracle care catalog carries its top-level records")
  Assert.isTrue(#LuaWriter.encode(oracleCatalog) > 1000, "the oracle care catalog encodes at full magnitude")
  oracleFs:close()

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local families = careRecipeFamilies()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("pokemon-care")
  Assert.isNil(phase1, "pokemon-care waits for its leaf projections before finalizing")
  Assert.isTrue(#prerequisites > 10, "phase one surfaces the care leaves")
  for _, family in ipairs(families) do
    if family.name ~= "pokemon-care" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      Assert.isTrue(metadata ~= nil, "care leaf projection adopts: " .. family.name)
      Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
    end
  end
  local phase2 = assert(plan:request("pokemon-care"), "pokemon-care finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "pokemon-care" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the pokemon-care finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the pokemon-care root carries its finalize payload")
  local dependsFamilies = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
  end
  Assert.isTrue(dependsFamilies["pokemon-care.catalog"], "the finalizer depends on the catalog leaf")
  Assert.isTrue(dependsFamilies["pokemon-care.trade-balloon"], "the finalizer depends on the balloon leaf")
  awaitReady(session, session:request({
    roots = { reference("pokemon-care") },
    jobs = { finalizeJob },
  }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.deepEqual(
    cache:loadLua(PokemonCareCache.catalogPath()), oracleCatalog,
    "recipe-flow catalog matches the Lua oracle")
  Assert.deepEqual(
    cache:loadLua(PokemonCareCache.hatchManifestPath()), oracleHatch.manifest,
    "recipe hatch manifest matches the Lua oracle")
  Assert.deepEqual(
    cache:loadLua(PokemonCareCache.tradeManifestPath()), oracleTrade.manifest,
    "recipe trade manifest matches the Lua oracle")
  Assert.deepEqual(
    cache:loadLua(PokemonCareCache.reminderManifestPath()), oracleReminder.manifest,
    "recipe reminder manifest matches the Lua oracle")
  Assert.equal(cache:read(PokemonCareCache.markerPath()), oracleMarker, "the one family marker matches exactly")
  for _, path in ipairs(PokemonCareCache.referencedHatchPaths(oracleHatch.manifest)) do
    Assert.equal(cache:read(path), oracleHatch.assets[path], "native hatch image matches the oracle: " .. path)
  end
  for _, path in ipairs(PokemonCareCache.tradeStagedPaths(oracleTrade.manifest)) do
    Assert.equal(cache:read(path), oracleTrade.assets[path], "native trade asset matches the oracle: " .. path)
  end
  for _, path in ipairs(PokemonCareCache.referencedReminderPaths(oracleReminder.manifest)) do
    Assert.equal(
      cache:read(path), oracleReminder.assets[path], "native reminder image matches the oracle: " .. path)
  end
  Assert.isTrue(PokemonCareCache.isReady(cache, oracleMarker), "the current cache accepts the native bundle")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
