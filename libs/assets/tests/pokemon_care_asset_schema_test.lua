-- The generated Day Care care family: a strict semantic catalog carrying the
-- source breeding and NPC trade tables plus the hatch and NPC trade
-- applications' own generated presentations. Validation rejects unknown fields, dangling shells, duplicated
-- entries, and stale schema identities; the cache publishes only validated
-- payloads behind its completion marker.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local PokemonCareAssetSchema = require("libs.assets.src.PokemonCareAssetSchema")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")

local T = {}

local function tradeRecord()
  return {
    offeredSpecies = "ONIX",
    requestedSpecies = "BELLSPROUT",
    personality = 9711,
    otId = 48926,
    ivs = { hp = 25, attack = 20, defense = 25, speed = 15, specialAttack = 15, specialDefense = 15 },
    contest = { cool = 0, beauty = 0, cute = 0, smart = 0, tough = 0 },
    heldItem = "PERSIM_BERRY",
    otGender = 0,
    language = "english",
    nickname = "Rocky",
    otName = "Rudy",
    unusedFlag = 0,
  }
end

local function catalog()
  return {
    schema = PokemonCareAssetSchema.CATALOG_SCHEMA,
    eggSpecies = { PIKACHU = "PICHU", SNORLAX = "MUNCHLAX" },
    eggMoves = { PICHU = { "REVERSAL", "BIDE" } },
    incense = { { baby = "MUNCHLAX", item = "FULL_INCENSE", parent = "SNORLAX" } },
    trades = { tradeRecord() },
    tutors = {
      moves = {
        { move = "MUD_SLAP", cost = 32, npc = "top_right" },
        { move = "SUPERPOWER", cost = 48, npc = "top_right" },
        { move = "HEADBUTT", cost = 0, npc = "headbutt" },
      },
      -- One dense list per runtime form: index 1 is the species' own row and a
      -- form-specific list follows only where the source distinguishes it.
      learnsets = { SNORLAX = { { "MUD_SLAP", "HEADBUTT" } }, GIRATINA = { { "MUD_SLAP" }, { "SUPERPOWER" } } },
    },
  }
end

-- One minimal valid trade presentation payload: the source window, every
-- played scene with its own layers, the chained scene's effect sprite sheet,
-- and the four bank-179 lines.
local function tradeManifest()
  local image = "data/generated/pokemon-care/trade/staged.png"
  local surface = { image = image, width = 256, height = 192 }
  local banked = {
    variants = {
      day = { image = image, width = 256, height = 512 },
      evening = { image = image, width = 256, height = 512 },
      night = { image = image, width = 256, height = 512 },
    },
  }
  local link =
    { link = true, indices = "data/generated/pokemon-care/trade/depart-2.indices.r8", width = 256, height = 256 }
  local affine = {
    affine = true,
    variants = {
      day = { image = image, width = 1024, height = 1024 },
      evening = { image = image, width = 1024, height = 1024 },
      night = { image = image, width = 1024, height = 1024 },
    },
  }
  return {
    schema = PokemonCareAssetSchema.TRADE_SCHEMA,
    window = { x = 16, y = 152, width = 216, height = 32 },
    scenes = {
      send = { layers = { surface } },
      depart = { layers = { affine, link } },
      recede = { layers = { banked } },
      exchange = { layers = { surface } },
      approach = { layers = { banked } },
      arrive = { layers = { affine, link } },
      receive = { layers = { surface } },
    },
    balloon = {
      model = {
        schema = "g4-model-v7",
        key = "trade-balloon",
        kind = "static",
        batches = {
          {
            geometry = {
              file = "data/generated/pokemon-care/trade/geometry/abc.g4gx",
              drawIndex = 0,
            },
            material = 0,
            node = 0,
            alphaClass = "opaque",
            cullMode = "back",
            polygonAlpha = 31,
            polygonMode = "modulation",
            polygonId = 0,
            translucentDepthWrite = false,
            depthEqual = false,
            lightMask = 0,
            fogEnabled = false,
            texMtxMode = 0,
            farClipEnabled = false,
            oneDotEnabled = false,
          },
        },
        materials = {
          {
            id = 0,
            name = "ball",
            baseColor = { r = 255, g = 255, b = 255, a = 255 },
            colors = {
              diffuse = { r = 255, g = 255, b = 255 },
              ambient = { r = 255, g = 255, b = 255 },
              specular = { r = 255, g = 255, b = 255 },
              emission = { r = 0, g = 0, b = 0 },
            },
            alphaMode = "opaque",
            polygonMode = "modulation",
            doubleSided = false,
            polygonAlpha = 31,
            texMtxMode = 0,
            texWidth = 8,
            texHeight = 8,
            wrap = { x = "clamp", y = "clamp" },
            flip = { x = false, y = false },
            diffuse = { r = 255, g = 255, b = 255, a = 255 },
            texture = {
              file = "data/generated/pokemon-care/trade/textures/abc.g4tx",
              textureName = "ball",
              paletteName = "ball",
            },
            textureFormat = 7,
            alphaUsage = { zeroTransparent = false, oneTransparent = false },
          },
        },
      },
      materialColors = { diffuseRgb555 = 0x6739, ambientRgb555 = 0x6739, specularRgb555 = 0, emissionRgb555 = 0 },
    },
    pictures = {
      baseY = 80,
      sentTileX = 20,
      receivedTileX = 2,
      heights = {
        ["BELLSPROUT/f0/male/plain"] = 0,
        ["BELLSPROUT/f0/female/plain"] = 2,
      },
      animations = {
        BELLSPROUT = {
          cryDelay = 4,
          steps = {
            { next = 1, duration = 6, xOffset = 0 },
            { next = 0, duration = 4, xOffset = -2 },
            { next = -2, duration = 2, xOffset = 0 },
            { next = -1, duration = 0, xOffset = 0 },
            { next = -1, duration = 0, xOffset = 0 },
            { next = -1, duration = 0, xOffset = 0 },
            { next = -1, duration = 0, xOffset = 0 },
            { next = -1, duration = 0, xOffset = 0 },
            { next = -1, duration = 0, xOffset = 0 },
            { next = -1, duration = 0, xOffset = 0 },
          },
        },
      },
    },
    sprites = {
      effect = {
        sequences = {
          { sequence = 0, frames = { { image = image, width = 8, height = 8, durationTicks = 4 } } },
          { sequence = 1, frames = { { image = image, width = 8, height = 8, durationTicks = 2 } } },
          { sequence = 2, frames = { { image = image, width = 8, height = 8, durationTicks = 1 } } },
          { sequence = 3, frames = { { image = image, width = 8, height = 8, durationTicks = 1 } } },
        },
      },
      streak = {
        sequences = {
          { sequence = 0, frames = { { image = image, width = 8, height = 16, durationTicks = 2 } } },
          { sequence = 1, frames = { { image = image, width = 8, height = 16, durationTicks = 2 } } },
        },
      },
    },
    messages = {
      send = { id = 0, text = "{sent} will be sent to {player}." },
      farewell = { id = 1, text = "Bye-bye, {sent}!" },
      received = { id = 2, text = "{player} sent over {received}." },
      takeCare = { id = 3, text = "Take good care of {received}!" },
    },
  }
end

-- One minimal valid hatch presentation payload: the family readiness contract
-- requires it beside the catalog the same job publishes.
local function hatchManifest()
  local image = "data/generated/pokemon-care/hatch/staged.png"
  local function surface()
    return { image = image, width = 8, height = 8 }
  end
  local function frame()
    return { image = image, width = 8, height = 8, offsetX = -4, offsetY = -4, durationTicks = 4 }
  end
  local function clip()
    return { playback = "loop", loopFrom = 1, totalTicks = 4, frames = { frame() } }
  end
  local function triple()
    return {
      foreground = { r = 255, g = 255, b = 255 },
      shadow = { r = 88, g = 88, b = 88 },
      background = { r = 0, g = 0, b = 0 },
    }
  end
  local particleSet = {
    emitters = { { id = 0, textureImage = image } },
    textures = { { image = image, width = 8, height = 8 } },
  }
  local steps = {}
  for index = 1, 10 do
    steps[index] = { next = 0, duration = 0, xOffset = 0 }
  end
  return {
    schema = PokemonCareAssetSchema.HATCH_SCHEMA,
    background = surface(),
    window = { x = 16, y = 152, width = 216, height = 32 },
    egg = { frames = { frame() } },
    bars = { frames = { frame() } },
    sub = {
      background = surface(),
      overlay = surface(),
      windows = {
        yes = { x = 32, y = 64, width = 192, height = 16 },
        no = { x = 32, y = 112, width = 192, height = 16 },
      },
      cursor = { idle = clip(), press = clip() },
    },
    texts = {
      hatched = { id = 0, tokens = { { kind = "glyph", code = 65, text = "A" } } },
      nicknameQuestion = { id = 1, tokens = { { kind = "glyph", code = 65, text = "A" } } },
      yes = { id = 2, tokens = { { kind = "glyph", code = 65, text = "A" } } },
      no = { id = 3, tokens = { { kind = "glyph", code = 65, text = "A" } } },
    },
    textColors = { window = triple(), answer = triple() },
    pictures = {
      heights = { ["PICHU/f0/male/plain"] = 32 },
      animations = { PICHU = { cryDelay = 20, steps = steps } },
      motion = {
        species = {
          PICHU = { program = 0, delay = 0, totalTicks = 1 },
        },
        programs = {
          [0] = {
            samples = {
              { durationTicks = 1, dx = 0, dy = 0, scaleX = 1, scaleY = 1, rotationTurns = 0, visible = true },
            },
          },
        },
      },
    },
    particles = { egg = particleSet, manaphy = particleSet },
  }
end

-- The reminder presentation's published shape: the source screens, its button
-- tiles, the source window rectangles in pixels and the compiled lines.
local function reminderManifest()
  local image = "data/generated/pokemon-care/reminder/staged.png"
  local function box(x, y, width, height)
    return { x = x, y = y, width = width, height = height }
  end
  return {
    schema = PokemonCareAssetSchema.REMINDER_SCHEMA,
    main = { image = image, width = 256, height = 256 },
    sub = { image = image, width = 256, height = 256 },
    buttons = { image = image, width = 512, height = 256 },
    scrollArrows = {
      up = { image = image, width = 40, height = 24 },
      down = { image = image, width = 40, height = 24 },
    },
    windows = {
      categoryLabel = box(136, 32, 48, 16),
      powerLabel = box(136, 48, 48, 16),
      accuracyLabel = box(136, 64, 64, 16),
      power = box(224, 48, 24, 16),
      accuracy = box(224, 64, 24, 16),
      description = box(136, 80, 120, 80),
      message = box(16, 152, 216, 32),
      title = box(8, 0, 240, 24),
      teach = box(120, 168, 64, 24),
      returnButton = box(192, 168, 64, 24),
      list = box(40, 32, 80, 128),
      knownTitle = box(8, 0, 160, 24),
      knownMoves = box(152, 40, 80, 128),
      monName = box(16, 40, 72, 64),
      promptYes = box(208, 80, 48, 32),
      promptNo = box(208, 112, 48, 32),
    },
    messages = {
      { id = 1, text = "Teach the move {move}?" },
      { id = 2, text = "Give up trying to teach a new move to {mon}?" },
      { id = 12, text = "Should the move {move} be remembered?" },
      { id = 22, text = "CATEGORY" },
    },
  }
end

local function cacheFs(backend)
  return CacheFs.forVersion("heartgold", backend or FakeCache.new())
end

local function stage(cacheFsValue, payload, marker, hatch, trade, reminder)
  cacheFsValue:writeLua(PokemonCareCache.catalogPath(), payload)
  cacheFsValue:writeLua(PokemonCareCache.hatchManifestPath(), hatch or hatchManifest())
  cacheFsValue:writeLua(PokemonCareCache.tradeManifestPath(), trade or tradeManifest())
  cacheFsValue:writeLua(PokemonCareCache.reminderManifestPath(), reminder or reminderManifest())
  cacheFsValue:write(PokemonCareCache.markerPath(), marker)
end

local function markerFor(payload)
  return PokemonCareCache.marker(string.rep("a", 40), tostring(#payload))
end

function T.cache_identity_comes_from_the_shared_contract()
  Assert.equal(PokemonCareCache.FORMAT, DerivedAssetContract.pokemonCare.cacheFormat)
  Assert.equal(PokemonCareCache.CATALOG_SCHEMA, DerivedAssetContract.pokemonCare.catalogSchema)
end

function T.catalog_validation_accepts_the_source_tables()
  Assert.isTrue(PokemonCareAssetSchema.isValidCatalog(catalog()), "the source shape validates")
end

function T.catalog_validation_rejects_unknown_fields_and_stale_schemas()
  local extra = catalog()
  extra.version = "soulsilver"
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(extra), "an unknown field fails validation")

  local stale = catalog()
  stale.schema = "g4-pokemon-care-catalog-v0"
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(stale), "a stale schema identity fails validation")

  local empty = catalog()
  empty.eggSpecies = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(empty), "an empty egg-species table fails validation")
end

function T.catalog_validation_rejects_malformed_move_and_incense_rows()
  local repeated = catalog()
  repeated.eggMoves.PICHU = { "REVERSAL", "REVERSAL" }
  Assert.isTrue(PokemonCareAssetSchema.isValidCatalog(repeated), "the source list may repeat a move inside one block")

  local emptyBlock = catalog()
  emptyBlock.eggMoves.PICHU = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(emptyBlock), "an empty egg-move block fails validation")

  local brokenRow = catalog()
  brokenRow.incense = { { baby = "MUNCHLAX", item = "FULL_INCENSE" } }
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(brokenRow), "an incomplete incense row fails validation")

  local repeatedBaby = catalog()
  repeatedBaby.incense = {
    { baby = "MUNCHLAX", item = "FULL_INCENSE", parent = "SNORLAX" },
    { baby = "MUNCHLAX", item = "LAX_INCENSE", parent = "WOBBUFFET" },
  }
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(repeatedBaby), "a repeated incense baby fails validation")
end

-- The NPC trade records are part of the same strict catalog: every identity
-- column is required, the individual values and contest values are bounded, and
-- the source's unused ability and sheen columns are not carried at all.
function T.catalog_validation_covers_the_npc_trade_records()
  local withoutTrades = catalog()
  withoutTrades.trades = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(withoutTrades), "an empty trade table fails validation")

  local missingNickname = catalog()
  missingNickname.trades[1].nickname = nil
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(missingNickname), "a trade record needs its nickname")

  local badIv = catalog()
  badIv.trades[1].ivs.speed = 32
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(badIv), "an out-of-range individual value fails")

  local badGender = catalog()
  badGender.trades[1].otGender = 2
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(badGender), "an unknown OT gender fails")

  local carriedSheen = catalog()
  carriedSheen.trades[1].sheen = 0
  Assert.isFalse(
    PokemonCareAssetSchema.isValidCatalog(carriedSheen),
    "the source's unused sheen column is never published"
  )
end

-- The move tutor tables are part of the same strict catalog: the inventory is
-- one ordered list of source rows and every species list names inventory moves
-- only, so the runtime never prices a move the inventory does not carry.
function T.catalog_validation_covers_the_move_tutor_tables()
  local withoutTutors = catalog()
  withoutTutors.tutors = nil
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(withoutTutors), "the catalog needs its tutor tables")

  local emptyInventory = catalog()
  emptyInventory.tutors.moves = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(emptyInventory), "an empty tutor inventory fails")

  local unknownNpc = catalog()
  unknownNpc.tutors.moves[1].npc = "frontier_shop"
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(unknownNpc), "an unknown tutor selector fails")

  local badCost = catalog()
  badCost.tutors.moves[1].cost = 256
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(badCost), "a non-source price fails")

  local repeatedMove = catalog()
  repeatedMove.tutors.moves[2] = { move = "MUD_SLAP", cost = 48, npc = "top_right" }
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(repeatedMove), "a repeated inventory move fails")

  local outsideInventory = catalog()
  outsideInventory.tutors.learnsets.SNORLAX = { { "FLAMETHROWER" } }
  Assert.isFalse(
    PokemonCareAssetSchema.isValidCatalog(outsideInventory),
    "a species list naming a move outside the inventory fails"
  )

  local repeatedLearn = catalog()
  repeatedLearn.tutors.learnsets.SNORLAX = { { "MUD_SLAP", "MUD_SLAP" } }
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(repeatedLearn), "a repeated learnable move fails")

  local emptyForms = catalog()
  emptyForms.tutors.learnsets.SNORLAX = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(emptyForms), "a species without its own row fails")

  local spareField = catalog()
  spareField.tutors.moves[1].slot = 0
  Assert.isFalse(PokemonCareAssetSchema.isValidCatalog(spareField), "an unknown tutor row field fails")
end

function T.trade_manifest_validation_rejects_unknown_fields_and_stale_schemas()
  do
    local ok, failure = pcall(PokemonCareAssetSchema.assertTradeManifest, tradeManifest())
    Assert.isTrue(ok, "the trade payload validates: " .. tostring(failure))
  end

  local extra = tradeManifest()
  extra.version = "soulsilver"
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(extra), "an unknown field fails validation")

  local stale = tradeManifest()
  stale.schema = "g4-pokemon-care-trade-v0"
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(stale), "a stale schema identity fails validation")

  local missingBanks = tradeManifest()
  missingBanks.scenes.recede.layers[1].variants.night = nil
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(missingBanks),
    "a banked surface carries every time-of-day bank"
  )

  local mixed = tradeManifest()
  mixed.scenes.send.layers[1] = {
    image = "data/generated/pokemon-care/trade/staged.png",
    width = 8,
    height = 8,
    variants = mixed.scenes.depart.layers[1].variants,
  }
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(mixed),
    "a layer carries either one surface or its banks, never both"
  )

  local missingPhase = tradeManifest()
  missingPhase.scenes.approach = nil
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(missingPhase),
    "every played phase carries its own source scene"
  )

  local emptyScene = tradeManifest()
  emptyScene.scenes.receive.layers = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(emptyScene), "a scene draws at least one source layer")

  local missingLine = tradeManifest()
  missingLine.messages.takeCare = nil
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(missingLine), "the four source lines are required")

  local unindexed = tradeManifest()
  unindexed.scenes.depart.layers[2].indices = nil
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(unindexed),
    "the link layer publishes its palette-index plane"
  )

  local indexedText = tradeManifest()
  indexedText.scenes.send.layers[1].indices = "data/generated/pokemon-care/trade/send-1.indices.r8"
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(indexedText), "only the link layer carries an index plane")

  local surfacedLink = tradeManifest()
  surfacedLink.scenes.depart.layers[2] = {
    link = true,
    indices = "data/generated/pokemon-care/trade/depart-2.indices.r8",
    width = 256,
    height = 256,
    image = "data/generated/pokemon-care/trade/depart-2.g4im",
  }
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(surfacedLink),
    "the link layer carries no surface: the source never loads its palette"
  )

  local unlit = tradeManifest()
  unlit.balloon.materialColors = nil
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(unlit), "the balloon carries its material color registers")

  local unanimated = tradeManifest()
  unanimated.pictures.animations = nil
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(unanimated),
    "the pictures carry each species' front animation"
  )

  local shortScript = tradeManifest()
  shortScript.pictures.animations.BELLSPROUT.steps[10] = nil
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(shortScript),
    "a front animation carries its ten script entries"
  )

  local farJump = tradeManifest()
  farJump.pictures.animations.BELLSPROUT.steps[3].next = -12
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(farJump), "a loop entry jumps back inside its own script")

  local missingSheet = tradeManifest()
  missingSheet.sprites.effect = nil
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(missingSheet), "the effect sheet is required")

  local emptySheet = tradeManifest()
  emptySheet.sprites.effect.sequences = {}
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(emptySheet),
    "the effect sheet realizes at least one animation sequence"
  )

  local repeatedSequence = tradeManifest()
  repeatedSequence.sprites.effect.sequences[2].sequence = 0
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(repeatedSequence),
    "a sheet publishes each source sequence once"
  )

  local untimedFrame = tradeManifest()
  untimedFrame.sprites.effect.sequences[1].frames[1].durationTicks = nil
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(untimedFrame),
    "a sprite frame carries its source duration"
  )

  local blankWithPixels = tradeManifest()
  blankWithPixels.sprites.effect.sequences[1].frames[1].blank = true
  Assert.isFalse(PokemonCareAssetSchema.isValidTradeManifest(blankWithPixels), "a blank frame carries no staged pixels")

  local blankFrame = tradeManifest()
  blankFrame.sprites.effect.sequences[4].frames[2] = { blank = true, durationTicks = 3 }
  Assert.isTrue(
    PokemonCareAssetSchema.isValidTradeManifest(blankFrame),
    "the source's blank animation frames carry their own timing"
  )

  local unnamedImage = tradeManifest()
  unnamedImage.sprites.effect.sequences[1].frames[1].image = 8
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(unnamedImage),
    "a sprite frame names its staged image path"
  )

  local looping = tradeManifest()
  looping.sprites.effect.sequences[1].loopStart = 0
  Assert.isTrue(PokemonCareAssetSchema.isValidTradeManifest(looping), "a looping sequence names its loop start frame")
  local strayLoop = tradeManifest()
  strayLoop.sprites.effect.sequences[1].loopStart = 1
  Assert.isFalse(
    PokemonCareAssetSchema.isValidTradeManifest(strayLoop),
    "a loop start names one of the sequence's own frames"
  )
end

function T.readiness_proves_the_marker_and_payload()
  local fs = cacheFs()
  local payload = catalog()
  local marker = markerFor(payload)
  Assert.isFalse(PokemonCareCache.isReady(fs, marker), "a cold cache is not ready")
  stage(fs, payload, marker)
  Assert.isTrue(PokemonCareCache.isReady(fs, marker), "a staged payload behind its marker is ready")
  Assert.equal(PokemonCareCache.loadCatalog(fs).schema, payload.schema, "the runtime load returns the payload")
  Assert.isFalse(PokemonCareCache.isReady(fs, marker .. ":stale"), "a superseded marker is not ready")

  local invalid = catalog()
  invalid.incense = {}
  local invalidMarker = markerFor("invalid")
  stage(fs, invalid, invalidMarker)
  Assert.isFalse(PokemonCareCache.isReady(fs, invalidMarker), "an invalid payload never reports ready")
end

function T.hatch_manifest_validation_rejects_unknown_fields_and_stale_schemas()
  Assert.isTrue(PokemonCareAssetSchema.isValidHatchManifest(hatchManifest()), "the hatch payload validates")

  local extra = hatchManifest()
  extra.version = "soulsilver"
  Assert.isFalse(PokemonCareAssetSchema.isValidHatchManifest(extra), "an unknown field fails validation")

  local stale = hatchManifest()
  stale.schema = "g4-pokemon-care-hatch-v1"
  Assert.isFalse(PokemonCareAssetSchema.isValidHatchManifest(stale), "a stale schema identity fails validation")

  local noFrames = hatchManifest()
  noFrames.egg.frames = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidHatchManifest(noFrames), "an empty animation group fails")

  local noParticles = hatchManifest()
  noParticles.particles.egg.emitters = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidHatchManifest(noParticles), "an empty particle set fails")

  local noTokens = hatchManifest()
  noTokens.texts.yes.tokens = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidHatchManifest(noTokens), "an empty message template fails")

  local badClip = hatchManifest()
  badClip.sub.cursor.press.loopFrom = 2
  Assert.isFalse(PokemonCareAssetSchema.isValidHatchManifest(badClip), "a cursor loop outside its frames fails")

  local badColor = hatchManifest()
  badColor.textColors.window.foreground.r = 256
  Assert.isFalse(PokemonCareAssetSchema.isValidHatchManifest(badColor), "a byte colour outside 0..255 fails")

  local badPictures = hatchManifest()
  badPictures.pictures.animations.PICHU.steps = {}
  Assert.isFalse(PokemonCareAssetSchema.isValidHatchManifest(badPictures), "a species animation needs ten steps")
end

function T.readiness_requires_the_hatch_presentation()
  local fs = cacheFs()
  local payload = catalog()
  local marker = markerFor(payload)
  stage(fs, payload, marker)
  Assert.isTrue(PokemonCareCache.isReady(fs, marker), "a staged family is ready")
  local stale = hatchManifest()
  stale.schema = "g4-pokemon-care-hatch-v1"
  local withoutHatch = cacheFs()
  stage(withoutHatch, payload, marker, stale)
  Assert.isFalse(PokemonCareCache.isReady(withoutHatch, marker), "a family without its hatch payload is not ready")
end

function T.readiness_requires_the_trade_presentation()
  local payload = catalog()
  local marker = markerFor(payload)
  local stale = tradeManifest()
  stale.schema = "g4-pokemon-care-trade-v0"
  local withoutTrade = cacheFs()
  stage(withoutTrade, payload, marker, nil, stale)
  Assert.isFalse(PokemonCareCache.isReady(withoutTrade, marker), "a family without its trade payload is not ready")
  Assert.equal(
    #PokemonCareCache.referencedTradePaths(tradeManifest()),
    1,
    "the trade family requests one staged image per distinct surface"
  )
end

return { tests = T }
