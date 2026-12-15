-- Exact boxed representation: fixed reference byte vectors prove clear
-- block layout, checksum, permutation, and cipher compatibility beyond
-- round trips, while decoding rejects corruption and never invents
-- party-only state.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local Mon = require("libs.mons.src.Mon")
local MonsErrors = require("libs.mons.src.errors")

local T = {}

local FIRST_HEX =
  "e30f5cd8000052bc85b3f9aa6d9273b27f78fb8f97cec9ee59bdaf5b54b48f821609473026eda0ee31f0de0a591efe6dd3fa8615961cb5a60c3c15732e4163ccc29f6d8a6e2bfd888b36e4940542f0ac43906a77ffd196f12ae0b6ab1242ab3e3a05c1cd2454b844ee21de36718d5c6425ba306d403c94d3b928f41ba6e4bfff630ec561327fc7d3"
local SECOND_HEX =
  "1227c05b00004b6a0a6111434b445019c85fc730827d6a2eb134a1bbf5087135cc74763de613b8004bafcefd58032e0cc9b3598a2664c93ce6985262c19deebdf87c9b4b400b20f87248fab2f0a558d8574b687e6823a72632f5525b6782ee6045b67fd8b8353e9c0bda299469988e9626ab6e398b0b44e99ba285d6b19416c8168a42defbbe1e78"
local THIRD_HEX =
  "904a7490000050ed0d24df454ea23e100e8019150dcdc2c6477a8feb525662be51642dc8f07aa67cd4f703b3497c103d03ea0cd90b9b4fc63e1b22138dcbdf0b01ba3f4ed8428b4419ca83004b6bc929cb876a3c4c4806cdfa3d1a702aee6fc1cf18d2fdb8d8952ac8f4d1096e01baff176ca81648b63953855e6bff38cb2369ff0cf3e89371df00"
local FOURTH_HEX =
  "bf61d8130000b1475979be94974b09168e71847a5592daabb89e04203fb378979e94c02bb8a1551b257ebb7cc58d8a9be51163083953e41409f470c1f277598d1126d8fb67e3b51f4df2cb46b3e3d37bde5dc24a492868aa097fd6f1c88b1c8947a958c7b4e8e2cfd1975ba15b817ae9e74b05ef565cfe9f2430bb4fc38585ad232feadfecf0e76d"

local function throwsCode(code, fn)
  local err = Assert.throws(fn)
  Assert.isTrue(Errors.is(err), "expected a structured error")
  Assert.equal(err.code, code)
end

local function origin()
  return {
    trainerId = 2271560481,
    trainerName = "RED",
    trainerGender = 0,
    game = "heartgold",
    ball = "POKE_BALL",
    language = "english",
  }
end

local function met(location, level, terrain)
  return {
    location = location,
    date = { year = 2009, month = 9, day = 13 },
    level = level,
    terrain = terrain,
  }
end

function T.boxed_bytes_match_reference_vectors_and_decode_exactly()
  local catalog = CatalogFixture.makeCatalog()
  local context = CatalogFixture.domainContext(catalog)
  local Mon = require("libs.mons.src.Mon")
  local BoxCodec = require("libs.mons.src.gen4.BoxCodec")

  local firstMaker = CatalogFixture.makeFactory(0x10000024, catalog)
  local first = firstMaker:createNormal(CatalogFixture.normalRequest({ level = 5 }))
  Assert.equal(CatalogFixture.toHex(BoxCodec.encode(first, context)), FIRST_HEX)
  local firstProjection = {
    schema = Mon.SCHEMA,
    species = "CHIKORITA",
    form = 0,
    personality = 3629912035,
    experience = 135,
    friendship = 70,
    ability = "OVERGROW",
    heldItem = "NONE",
    markings = 0,
    evs = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 },
    contest = { cool = 0, beauty = 0, cute = 0, smart = 0, tough = 0, sheen = 0 },
    moves = {
      { move = "TACKLE", pp = 35, ppUps = 0 },
      { move = "GROWL", pp = 40, ppUps = 0 },
    },
    ivs = { hp = 31, attack = 0, defense = 13, speed = 26, specialAttack = 20, specialDefense = 14 },
    isEgg = false,
    ribbons = { ds1 = 0, gba = 0, ds2 = 0 },
    fatefulEncounter = false,
    shinyLeaves = 0,
    egg = { location = 0 },
    met = met(7, 5, 4),
    origin = origin(),
    pokerus = 0,
    mood = 0,
  }
  local firstDecoded = BoxCodec.decode(CatalogFixture.fromHex(FIRST_HEX), context)
  Assert.deepEqual(firstDecoded, firstProjection)
  Assert.deepEqual(BoxCodec.project(first, context), firstProjection)

  local secondMaker = CatalogFixture.makeFactory(0x1000000D, catalog)
  local secondRaw = secondMaker:createNormal(CatalogFixture.normalRequest())
  secondRaw.contest = { cool = 200, beauty = 150, cute = 100, smart = 50, tough = 25, sheen = 60 }
  secondRaw.markings = 85
  secondRaw.ribbons = { ds1 = 1, gba = 32, ds2 = 1 }
  secondRaw.fatefulEncounter = true
  local second = Mon.validate(secondRaw, context)
  Assert.equal(CatalogFixture.toHex(BoxCodec.encode(second, context)), SECOND_HEX)
  local secondProjection = {
    schema = Mon.SCHEMA,
    species = "CHIKORITA",
    form = 0,
    personality = 1539319570,
    experience = 419,
    friendship = 70,
    ability = "OVERGROW",
    heldItem = "NONE",
    markings = 85,
    evs = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 },
    contest = { cool = 200, beauty = 150, cute = 100, smart = 50, tough = 25, sheen = 60 },
    moves = {
      { move = "TACKLE", pp = 35, ppUps = 0 },
      { move = "GROWL", pp = 40, ppUps = 0 },
      { move = "RAZOR_LEAF", pp = 25, ppUps = 0 },
      { move = "POISONPOWDER", pp = 35, ppUps = 0 },
    },
    ivs = { hp = 19, attack = 6, defense = 10, speed = 5, specialAttack = 0, specialDefense = 22 },
    isEgg = false,
    ribbons = { ds1 = 1, gba = 32, ds2 = 1 },
    fatefulEncounter = true,
    shinyLeaves = 0,
    egg = { location = 0 },
    met = met(7, 9, 4),
    origin = origin(),
    pokerus = 0,
    mood = 0,
  }
  Assert.deepEqual(BoxCodec.decode(CatalogFixture.fromHex(SECOND_HEX), context), secondProjection)
  Assert.deepEqual(BoxCodec.project(second, context), secondProjection)

  local thirdMaker = CatalogFixture.makeFactory(0x10000021, catalog)
  local thirdRaw = thirdMaker:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE", level = 5 }))
  thirdRaw.nickname = "LEAF"
  thirdRaw.heldItem = "SITRUS_BERRY"
  thirdRaw.shinyLeaves = 42
  thirdRaw.pokerus = 19
  thirdRaw.mood = -5
  local third = Mon.validate(thirdRaw, context)
  Assert.equal(CatalogFixture.toHex(BoxCodec.encode(third, context)), THIRD_HEX)
  local thirdProjection = {
    schema = Mon.SCHEMA,
    species = "TOTODILE",
    form = 0,
    personality = 2423540368,
    experience = 135,
    friendship = 70,
    ability = "TORRENT",
    heldItem = "SITRUS_BERRY",
    markings = 0,
    evs = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 },
    contest = { cool = 0, beauty = 0, cute = 0, smart = 0, tough = 0, sheen = 0 },
    moves = {
      { move = "SCRATCH", pp = 35, ppUps = 0 },
      { move = "LEER", pp = 30, ppUps = 0 },
    },
    ivs = { hp = 6, attack = 21, defense = 12, speed = 7, specialAttack = 4, specialDefense = 28 },
    isEgg = false,
    nickname = "LEAF",
    ribbons = { ds1 = 0, gba = 0, ds2 = 0 },
    fatefulEncounter = false,
    shinyLeaves = 42,
    egg = { location = 0 },
    met = met(7, 5, 4),
    origin = origin(),
    pokerus = 19,
    mood = -5,
  }
  Assert.deepEqual(BoxCodec.decode(CatalogFixture.fromHex(THIRD_HEX), context), thirdProjection)
  Assert.deepEqual(BoxCodec.project(third, context), thirdProjection)

  local fourthMaker = CatalogFixture.makeFactory(0x1000000A, catalog)
  local fourthRaw = fourthMaker:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 100 }))
  fourthRaw.friendship = 255
  fourthRaw.markings = 255
  fourthRaw.shinyLeaves = 63
  fourthRaw.pokerus = 255
  fourthRaw.mood = 127
  fourthRaw.contest = { cool = 255, beauty = 255, cute = 255, smart = 255, tough = 255, sheen = 255 }
  fourthRaw.evs = { hp = 252, attack = 252, defense = 6, speed = 0, specialAttack = 0, specialDefense = 0 }
  fourthRaw.met.location = 11
  fourthRaw.met.terrain = 9
  local fourth = Mon.validate(fourthRaw, context)
  Assert.equal(CatalogFixture.toHex(BoxCodec.encode(fourth, context)), FOURTH_HEX)
  local fourthProjection = {
    schema = Mon.SCHEMA,
    species = "EEVEE",
    form = 0,
    personality = 332947903,
    experience = 1000000,
    friendship = 255,
    ability = "ADAPTABILITY",
    heldItem = "NONE",
    markings = 255,
    evs = { hp = 252, attack = 252, defense = 6, speed = 0, specialAttack = 0, specialDefense = 0 },
    contest = { cool = 255, beauty = 255, cute = 255, smart = 255, tough = 255, sheen = 255 },
    moves = {
      { move = "TACKLE", pp = 35, ppUps = 0 },
      { move = "TAIL_WHIP", pp = 30, ppUps = 0 },
      { move = "SAND_ATTACK", pp = 15, ppUps = 0 },
      { move = "QUICK_ATTACK", pp = 30, ppUps = 0 },
    },
    ivs = { hp = 26, attack = 26, defense = 9, speed = 17, specialAttack = 15, specialDefense = 3 },
    isEgg = false,
    ribbons = { ds1 = 0, gba = 0, ds2 = 0 },
    fatefulEncounter = false,
    shinyLeaves = 63,
    egg = { location = 0 },
    met = met(11, 100, 9),
    origin = origin(),
    pokerus = 255,
    mood = 127,
  }
  Assert.deepEqual(BoxCodec.decode(CatalogFixture.fromHex(FOURTH_HEX), context), fourthProjection)
  Assert.deepEqual(BoxCodec.project(fourth, context), fourthProjection)

  -- Decoding never invents party-only state the boxed bytes cannot carry.
  for _, bytes in ipairs({ FIRST_HEX, SECOND_HEX, THIRD_HEX, FOURTH_HEX }) do
    local decoded = BoxCodec.decode(CatalogFixture.fromHex(bytes), context)
    Assert.isNil(decoded.condition)
    Assert.isNil(decoded.mail)
    Assert.isNil(decoded.capsule)
  end

  -- A single altered bit breaks the checksum before anything is published.
  local stored = CatalogFixture.fromHex(FIRST_HEX)
  local last = string.byte(stored, 136)
  local tampered = stored:sub(1, 135) .. string.char((last + 1) % 256)
  throwsCode("MON_CODEC_INVALID", function()
    BoxCodec.decode(tampered, context)
  end)
  throwsCode("MON_CODEC_INVALID", function()
    BoxCodec.decode(stored:sub(1, 135), context)
  end)
end

function T.boxed_origin_games_round_trip_every_representable_native_identity()
  local catalog = CatalogFixture.makeCatalog()
  local context = CatalogFixture.domainContext(catalog)
  local Mon = require("libs.mons.src.Mon")
  local BoxCodec = require("libs.mons.src.gen4.BoxCodec")
  local mon = CatalogFixture.makeFactory(0x10000024, catalog):createNormal(CatalogFixture.normalRequest({ level = 5 }))
  for game, nativeId in pairs(CatalogFixture.GAMES) do
    mon.origin.game = game
    local canonical = Mon.validate(mon, context)
    local decoded = BoxCodec.decode(BoxCodec.encode(canonical, context), context)
    Assert.equal(decoded.origin.game, game)
    Assert.equal(context.games[decoded.origin.game], nativeId)
  end
end

-- The independently derived gift-egg vector: the pinned script-egg
-- record encodes to a stable 136-byte form whose cleared meeting
-- triple restores to absence, and malformed cleared dates never
-- encode. The vector below pins the full ciphered layout while the
-- semantic assertions carry the independent evidence.
local EGG_HEX =
  "710bea84000055d97dee6f5f17907144f47e78fe2694568103bf45a053c39ea03a9e4b98552bbf3f538e27cc85df643b01ea730f971191af62c6d82530ad60def9381481d18ed3623989c459eded8d19f245fe2d00328ffaf4f20a3714c70236518a38f7f6ca1e5d5495f02822d39c268512084705248170e2d1253c13d6db6321eb8454d0a9a941"

function T.gift_egg_bytes_carry_the_cleared_meeting_record()
  local catalog = CatalogFixture.makeCatalog()
  local context = CatalogFixture.domainContext(catalog)
  local BoxCodec = require("libs.mons.src.gen4.BoxCodec")
  local factory = CatalogFixture.makeFactory(0x12345678, catalog)
  local egg = factory:createScriptEgg({
    species = "PICHU",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = CatalogFixture.metDate(),
  })
  Assert.equal(CatalogFixture.toHex(BoxCodec.encode(egg, context)), EGG_HEX)
  local decoded = BoxCodec.decode(CatalogFixture.fromHex(EGG_HEX), context)
  Assert.isTrue(decoded.isEgg, "the vector stays an egg")
  Assert.isNil(decoded.nickname, "the vector keeps no custom nickname")
  Assert.equal(decoded.species, "PICHU")
  Assert.deepEqual(decoded.egg, { location = 2014, date = { year = 2009, month = 9, day = 13 } })
  Assert.equal(decoded.met.location, 0)
  Assert.isNil(decoded.met.date, "the all-zero triple restores to absence")
  Assert.equal(decoded.met.level, 0)
  Assert.equal(decoded.met.terrain, 0)
  Assert.equal(decoded.friendship, 20)
  decoded.condition = { currentHp = 0, effects = {} }
  decoded.capsule = { id = 0, seals = {} }
  decoded.mail = {}
  Assert.equal(CatalogFixture.toHex(BoxCodec.encode(decoded, context)), EGG_HEX)

  -- A single altered bit breaks the checksum before anything publishes,
  -- exactly like the ordinary vectors.
  local stored = CatalogFixture.fromHex(EGG_HEX)
  local last = string.byte(stored, 136)
  local tampered = stored:sub(1, 135) .. string.char((last + 1) % 256)
  throwsCode("MON_CODEC_INVALID", function()
    BoxCodec.decode(tampered, context)
  end)

  -- Malformed cleared dates never encode: a partial zero triple, a
  -- meeting level past the source ceiling, and an absent date outside the
  -- cleared meeting shape all fail at admission. A zero meeting level is the
  -- source's own hatched record and encodes like any other.
  throwsCode("MON_RECORD_INVALID", function()
    local partial = Mon.validate(egg, context)
    partial.met.date = { year = 2009, month = 0, day = 0 }
    BoxCodec.encode(partial, context)
  end)
  local hatched = factory:createNormal(CatalogFixture.normalRequest())
  hatched.met.level = 0
  Assert.notNil(BoxCodec.encode(hatched, context), "a hatched record encodes its cleared meeting level")
  throwsCode("MON_RECORD_INVALID", function()
    local overLevel = factory:createNormal(CatalogFixture.normalRequest())
    overLevel.met.level = 101
    BoxCodec.encode(overLevel, context)
  end)
  throwsCode("MON_RECORD_INVALID", function()
    local dateless = factory:createNormal(CatalogFixture.normalRequest())
    dateless.met.date = nil
    BoxCodec.encode(dateless, context)
  end)
end

function T.decoded_records_are_semantically_admitted_inside_the_codec_boundary()
  local catalog = CatalogFixture.makeCatalog()
  local context = CatalogFixture.domainContext(catalog)
  local BoxCodec = require("libs.mons.src.gen4.BoxCodec")
  local originalValidate = Mon.validate
  local validations = 0
  Mon.validate = function(...)
    validations = validations + 1
    return originalValidate(...)
  end
  local ok, decoded = pcall(BoxCodec.decode, CatalogFixture.fromHex(FIRST_HEX), context)
  Mon.validate = originalValidate

  Assert.isTrue(ok, "a valid boxed mon decodes")
  local decodedRecord = assert(decoded) --[[@as table<string, unknown>]]
  Assert.equal(validations, 1, "decoded semantic fields cross admission exactly once")
  Assert.isNil(decodedRecord.condition, "decode preserves the boxed projection shape")

  Mon.validate = function()
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "semantic admission rejected decoded data", {})
  end
  local malformed, err = pcall(BoxCodec.decode, CatalogFixture.fromHex(FIRST_HEX), context)
  Mon.validate = originalValidate
  Assert.isFalse(malformed, "semantic rejection prevents decoded data from escaping")
  Assert.isTrue(Errors.is(err), "semantic rejection remains structured at the byte boundary")
  Assert.equal(assert(err).code, "MON_CODEC_INVALID", "decode reports malformed semantic content as a codec failure")
end

-- Retail stored-field anchors, derived from the decomp layout rather than
-- the codec under test: gender codes are MON_MALE 0 / MON_FEMALE 1 /
-- MON_GENDERLESS 2 (include/constants/pokemon.h), the ball setter writes
-- classic items 1-16 to both ball bytes and Apricorn items 492-499 to
-- DP=BALL_POKE (4) / HGSS=17-24 (src/pokemon.c MON_DATA_POKEBALL), and the
-- location setter mirrors DP-compatible sections into both location fields
-- while HGSS-only sections store METLOC_FARAWAY_PLACE (3002) in the DP field
-- and the real section in the PtHGSS field. Personality values below sit in
-- permutation row 0, so the plain blocks lie in A, B, C, D order and the
-- checksum-seeded word cipher can be peeled off directly.
local function xor16(a, b)
  local value, place = 0, 1
  for _ = 1, 16 do
    if math.floor(a / place) % 2 ~= math.floor(b / place) % 2 then
      value = value + place
    end
    place = place * 2
  end
  return value
end

local function plainWords(bytes)
  local BinaryReader = require("libs.codec.src.BinaryReader")
  local Lcrng = require("libs.mons.src.gen4.Lcrng")
  local header = BinaryReader.new(bytes, "boxed record")
  local checksum = header:u16le(6)
  local body = BinaryReader.new(bytes:sub(9), "boxed body")
  local stream = Lcrng.new(checksum)
  local words = {}
  for offset = 0, 126, 2 do
    words[#words + 1] = xor16(body:u16le(offset), stream:nextU16())
  end
  return words
end

local function assembleBoxed(personality, words)
  local BinaryWriter = require("libs.codec.src.BinaryWriter")
  local Lcrng = require("libs.mons.src.gen4.Lcrng")
  local checksum = 0
  for _, word in ipairs(words) do
    checksum = (checksum + word) % 65536
  end
  local stream = Lcrng.new(checksum)
  local writer = BinaryWriter.new()
  writer:u32(personality)
  writer:u16(0)
  writer:u16(checksum)
  for _, word in ipairs(words) do
    writer:u16(xor16(word, stream:nextU16()))
  end
  return writer:tostring()
end

local function plainByte(words, offset)
  local word = words[math.floor(offset / 2) + 1]
  if offset % 2 == 0 then
    return word % 256
  end
  return math.floor(word / 256)
end

local function plainU16(words, offset)
  return plainByte(words, offset) + plainByte(words, offset + 1) * 256
end

local function setPlainWord(words, offset, value)
  words[math.floor(offset / 2) + 1] = value
end

local function retailMon(catalog, context, personality, species, ball, metLocation, eggLocation)
  local mon = CatalogFixture.makeFactory(0x10000024, catalog):createNormal(CatalogFixture.normalRequest({
    species = species,
    level = 5,
  }))
  mon.personality = personality
  mon.origin.ball = ball
  mon.met.location = metLocation
  mon.egg.location = eggLocation
  return Mon.validate(mon, context)
end

function T.retail_gender_ball_and_location_bytes_round_trip()
  local catalog = CatalogFixture.makeCatalog()
  local context = CatalogFixture.domainContext(catalog)
  local BoxCodec = require("libs.mons.src.gen4.BoxCodec")

  -- Male Chikorita (low personality byte 100 >= ratio 31), caught in a Fast
  -- Ball at the HGSS-only section 126 with an HGSS-only egg section.
  local male = retailMon(catalog, context, 100, "CHIKORITA", "FAST_BALL", 126, 2014)
  local maleBytes = BoxCodec.encode(male, context)
  local malePlain = plainWords(maleBytes)
  Assert.equal(math.floor(plainByte(malePlain, 56) / 2) % 4, 0, "MON_MALE stores gender code 0")
  Assert.equal(plainByte(malePlain, 96 + 27), 4, "Apricorn DP ball byte is BALL_POKE")
  Assert.equal(plainByte(malePlain, 96 + 30), 17, "Fast Ball HGSS byte is BALL_FAST")
  Assert.equal(plainU16(malePlain, 96 + 24), 3002, "HGSS-only met section stores FARAWAY in the DP field")
  Assert.equal(plainU16(malePlain, 32 + 30), 126, "HGSS-only met section stores the real section in PtHGSS")
  Assert.equal(plainU16(malePlain, 96 + 22), 3002, "HGSS-only egg section stores FARAWAY in the DP field")
  Assert.equal(plainU16(malePlain, 32 + 28), 2014, "HGSS-only egg section stores the real section in PtHGSS")
  local maleDecoded = BoxCodec.decode(maleBytes, context)
  Assert.equal(maleDecoded.origin.ball, "FAST_BALL")
  Assert.equal(maleDecoded.met.location, 126)
  Assert.equal(maleDecoded.egg.location, 2014)

  -- Female Chikorita (low byte 30 < ratio 31) in a classic ball at a
  -- DP-compatible section: both ball bytes and both location fields mirror.
  local female = retailMon(catalog, context, 30, "CHIKORITA", "POKE_BALL", 7, 0)
  local femalePlain = plainWords(BoxCodec.encode(female, context))
  Assert.equal(math.floor(plainByte(femalePlain, 56) / 2) % 4, 1, "MON_FEMALE stores gender code 1")
  Assert.equal(plainByte(femalePlain, 96 + 27), 4, "classic DP ball byte is the ball id")
  Assert.equal(plainByte(femalePlain, 96 + 30), 4, "classic HGSS ball byte is the ball id")
  Assert.equal(plainU16(femalePlain, 96 + 24), 7, "DP-compatible met section mirrors into the DP field")
  Assert.equal(plainU16(femalePlain, 32 + 30), 7, "DP-compatible met section mirrors into the PtHGSS field")

  -- Genderless Shedinja caught in a Park Ball stores code 2 and byte 25.
  local genderless = retailMon(catalog, context, 100, "SHEDINJA", "PARK_BALL", 7, 0)
  local genderlessBytes = BoxCodec.encode(genderless, context)
  local genderlessPlain = plainWords(genderlessBytes)
  Assert.equal(math.floor(plainByte(genderlessPlain, 56) / 2) % 4, 2, "MON_GENDERLESS stores gender code 2")
  Assert.equal(plainByte(genderlessPlain, 96 + 30), 25, "Park Ball HGSS byte is BALL_PARK")
  Assert.equal(BoxCodec.decode(genderlessBytes, context).origin.ball, "PARK_BALL")
end

function T.decode_ignores_stale_padding_and_unused_bits()
  local catalog = CatalogFixture.makeCatalog()
  local context = CatalogFixture.domainContext(catalog)
  local BoxCodec = require("libs.mons.src.gen4.BoxCodec")
  local mon = retailMon(catalog, context, 100, "CHIKORITA", "POKE_BALL", 7, 0)
  local words = plainWords(BoxCodec.encode(mon, context))
  -- Words after the nickname terminator ("CHIKORITA" + EOS occupies the
  -- first ten Block C words) are stale in retail records, and the top two
  -- shiny-leaves bits are unused.
  setPlainWord(words, 64 + 20, 0x1234)
  local leavesOffset = 32 + 25
  local leavesIndex = math.floor(leavesOffset / 2) + 1
  words[leavesIndex] = (words[leavesIndex] % 256) + (192 + plainByte(words, leavesOffset) % 64) * 256
  local decoded = BoxCodec.decode(assembleBoxed(100, words), context)
  Assert.equal(decoded.species, "CHIKORITA")
  Assert.equal(decoded.shinyLeaves, 0)
end

return { tests = T }
