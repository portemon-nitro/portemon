-- Synthetic catalog and domain-test helpers for the mon domain package.
-- The asset root built here satisfies the generated mon catalog contract so
-- domain tests exercise the locked catalog shape without touching ROM data
-- or the produced cache. Item identity comes from the shared item fixture:
-- the mon root carries no item collection. Glyph codes below are the real
-- field-font codes for the covered characters. Native game, language, item,
-- and ball identities are the fixed translation tables the domain tests
-- assume at every codec and legality boundary.

local MonAssetSchema = require("libs.assets.src.MonAssetSchema")

local CatalogFixture = {}

CatalogFixture.CHARMAP = {
  A = 0x12B,
  B = 0x12C,
  C = 0x12D,
  D = 0x12E,
  E = 0x12F,
  F = 0x130,
  G = 0x131,
  H = 0x132,
  I = 0x133,
  J = 0x134,
  K = 0x135,
  L = 0x136,
  M = 0x137,
  N = 0x138,
  O = 0x139,
  P = 0x13A,
  Q = 0x13B,
  R = 0x13C,
  S = 0x13D,
  T = 0x13E,
  U = 0x13F,
  V = 0x140,
  W = 0x141,
  X = 0x142,
  Y = 0x143,
  Z = 0x144,
  -- The lowercase glyphs of the default rival name.
  i = 0x159,
  l = 0x15C,
  v = 0x16B,
  e = 0x14F,
  r = 0x16A,
  ["0"] = 0x121,
  ["1"] = 0x122,
  ["2"] = 0x123,
  ["3"] = 0x124,
  ["4"] = 0x125,
  ["5"] = 0x126,
  ["6"] = 0x127,
  ["7"] = 0x128,
  ["8"] = 0x129,
  ["9"] = 0x12A,
  ["-"] = 0x1BE,
  [" "] = 0x1DE,
}

CatalogFixture.GAMES = {
  sapphire = 1,
  ruby = 2,
  emerald = 3,
  firered = 4,
  leafgreen = 5,
  heartgold = 7,
  soulsilver = 8,
  diamond = 10,
  pearl = 11,
  platinum = 12,
  gamecube = 15,
}
CatalogFixture.LANGUAGES = { english = 2 }
CatalogFixture.ITEMS = {
  NONE = 0,
  POKE_BALL = 4,
  GREAT_BALL = 3,
  SITRUS_BERRY = 158,
  SAFARI_BALL = 14,
  FAST_BALL = 492,
  PARK_BALL = 500,
}
CatalogFixture.BALLS = { POKE_BALL = 4, GREAT_BALL = 3, SAFARI_BALL = 14, FAST_BALL = 492, PARK_BALL = 500 }

function CatalogFixture.profile()
  return { name = "RED", gender = 0, trainerId = 2271560481 }
end

function CatalogFixture.metDate()
  return { year = 2009, month = 9, day = 13 }
end

local function statSet(hp, attack, defense, speed, specialAttack, specialDefense)
  return {
    hp = hp,
    attack = attack,
    defense = defense,
    speed = speed,
    specialAttack = specialAttack,
    specialDefense = specialDefense,
  }
end

-- Compiled move priority rides beside the strike facts so ordering
-- reads it without reaching back into source data. Only moves with a
-- real priority bracket name one; everything else stays at zero.
---@param priority integer? compiled priority bracket, zero when absent
local function moveEntry(nativeId, name, description, category, power, moveType, accuracy, basePp, priority, effect)
  local contactMoves = {
    [10] = true, -- Scratch
    [15] = true, -- Cut
    [33] = true, -- Tackle
    [75] = true, -- Razor Leaf
    [98] = true, -- Quick Attack
    [165] = true, -- Struggle
    [344] = true, -- Volt Tackle
  }
  return {
    nativeId = nativeId,
    name = name,
    description = description,
    effect = effect or 0,
    category = category,
    power = power,
    moveType = moveType,
    accuracy = accuracy,
    basePp = basePp,
    effectChance = 0,
    range = 0,
    priority = priority or 0,
    flags = 0,
    unknownC = 0,
    contestType = 0,
    battle = {
      behavior = { key = power > 0 and "damage" or "status", params = {} },
      target = "range_0",
      flags = {
        dealsDamage = power > 0,
        checksAccuracy = accuracy > 0,
        contact = contactMoves[nativeId] == true,
        protectable = true,
        flinchEligible = false,
        reflectable = false,
        snatchable = false,
        mirrorable = false,
      },
    },
  }
end

local function abilityEntry(nativeId, name)
  return { nativeId = nativeId, name = name, description = name }
end

local function formEntry(baseStats, types, abilities, tmhm, levelUpMoves, icon, portrait, follower, abilitySlots)
  local slots = abilitySlots
  if slots == nil then
    slots = { abilities[1], abilities[2] or "NONE" }
  end
  return {
    baseStats = baseStats,
    types = types,
    abilities = abilities,
    abilitySlots = slots,
    tmhm = tmhm,
    levelUpMoves = levelUpMoves,
    evolutions = {},
    icon = icon,
    portrait = portrait,
    follower = follower,
    performance = {
      power = { base = 3, min = 2, max = 5 },
      skill = { base = 3, min = 2, max = 5 },
      speed = { base = 3, min = 2, max = 5 },
      jump = { base = 3, min = 2, max = 5 },
      stamina = { base = 3, min = 2, max = 5 },
    },
  }
end

local function learnset(list)
  local out = {}
  for _, item in ipairs(list) do
    out[#out + 1] = { level = item[1], move = item[2] }
  end
  return out
end

local function speciesEntry(fields)
  return {
    nativeId = fields.nativeId,
    name = fields.name,
    growthCurve = fields.growthCurve,
    baseFriendship = 70,
    genderRatio = fields.genderRatio,
    eggCycles = 20,
    eggGroups = fields.eggGroups,
    catchRate = 45,
    marshRate = fields.marshRate or 100,
    baseExpYield = fields.baseExpYield,
    evYield = fields.evYield,
    heldItems = {
      common = { item = "NONE", nativeId = 0 },
      rare = { item = "NONE", nativeId = 0 },
    },
    color = 3,
    flip = false,
    forms = fields.forms,
  }
end

local function growthTables()
  local curves = {}
  local mediumSlow = {}
  local mediumFast = {}
  local fast = {}
  local slow = {}
  local erratic = {}
  local fluctuating = {}
  for level = 1, 100 do
    local cube = level * level * level
    mediumSlow[level] = math.floor(6 * cube / 5) - 15 * level * level + 100 * level - 140
    mediumFast[level] = cube
    fast[level] = math.floor(4 * cube / 5)
    slow[level] = math.floor(5 * cube / 4)
    if level <= 50 then
      erratic[level] = math.floor(cube * (100 - level) / 50)
    elseif level <= 68 then
      erratic[level] = math.floor(cube * (150 - level) / 100)
    elseif level <= 98 then
      erratic[level] = math.floor(cube * math.floor((1911 - 10 * level) / 3) / 500)
    else
      erratic[level] = math.floor(cube * (160 - level) / 100)
    end
    if level <= 15 then
      fluctuating[level] = math.floor(cube * (math.floor((level + 1) / 3) + 24) / 50)
    elseif level <= 36 then
      fluctuating[level] = math.floor(cube * (level + 14) / 50)
    else
      fluctuating[level] = math.floor(cube * (math.floor(level / 2) + 32) / 50)
    end
  end
  curves.medium_slow = mediumSlow
  curves.medium_fast = mediumFast
  curves.fast = fast
  curves.slow = slow
  curves.erratic = erratic
  curves.fluctuating = fluctuating
  -- The closed forms drift around zero at level one while every real table
  -- opens at exactly zero experience, so pin the first entry. All level-two
  -- values are already positive, which keeps every curve non-decreasing.
  for _, curve in pairs({ mediumSlow, mediumFast, fast, slow, erratic, fluctuating }) do
    curve[1] = 0
  end
  local unused = {}
  for level = 1, 100 do
    unused[level] = 0
  end
  curves.unused_6 = unused
  curves.unused_7 = unused
  return curves
end

function CatalogFixture.buildAssetRoot()
  local root = {
    schema = "g4-mon-catalog-v8",
    version = { id = "heartgold", language = "english" },
    species = {
      CHIKORITA = speciesEntry({
        nativeId = 152,
        name = "CHIKORITA",
        growthCurve = "medium_slow",
        genderRatio = 31,
        eggGroups = { "monster", "grass" },
        baseExpYield = 64,
        evYield = statSet(0, 0, 0, 0, 0, 1),
        forms = {
          [0] = formEntry(
            statSet(45, 49, 65, 45, 49, 65),
            { "grass" },
            { "OVERGROW" },
            { "BULLET_SEED", "CUT", "TOXIC" },
            learnset({
              { 1, "TACKLE" },
              { 1, "GROWL" },
              { 1, "TACKLE" },
              { 6, "RAZOR_LEAF" },
              { 9, "POISONPOWDER" },
              { 12, "SYNTHESIS" },
              { 15, "REFLECT" },
            }),
            "CHIKORITA/f0",
            "CHIKORITA/f0/male/plain",
            { visualId = 20153, size = 4, objectParam = 1024 }
          ),
        },
      }),
      JIRACHI = speciesEntry({
        nativeId = 385,
        name = "JIRACHI",
        growthCurve = "slow",
        genderRatio = 255,
        eggGroups = { "legendary", "legendary" },
        baseExpYield = 255,
        evYield = statSet(3, 0, 0, 0, 0, 0),
        forms = {
          [0] = formEntry(
            statSet(100, 100, 100, 100, 100, 100),
            { "steel", "psychic" },
            { "SERENE_GRACE" },
            { "TOXIC" },
            learnset({
              { 1, "TACKLE" },
              { 1, "GROWL" },
            }),
            "JIRACHI/f0",
            "JIRACHI/f0/male/plain"
          ),
        },
      }),
      TOTODILE = speciesEntry({
        nativeId = 158,
        name = "TOTODILE",
        growthCurve = "medium_slow",
        genderRatio = 31,
        eggGroups = { "monster", "water" },
        baseExpYield = 66,
        evYield = statSet(0, 1, 0, 0, 0, 0),
        forms = {
          [0] = formEntry(
            statSet(50, 65, 64, 43, 44, 48),
            { "water" },
            { "TORRENT" },
            { "CUT" },
            learnset({ { 1, "SCRATCH" }, { 1, "LEER" }, { 6, "WATER_GUN" } }),
            "TOTODILE/f0",
            "TOTODILE/f0/male/plain",
            { visualId = 20154, size = 4, objectParam = 1025 }
          ),
        },
      }),
      EEVEE = speciesEntry({
        nativeId = 133,
        name = "EEVEE",
        growthCurve = "medium_fast",
        genderRatio = 31,
        eggGroups = { "field", "field" },
        baseExpYield = 92,
        evYield = statSet(0, 0, 0, 0, 0, 1),
        forms = {
          [0] = formEntry(
            statSet(55, 55, 50, 55, 45, 65),
            { "normal" },
            { "RUN_AWAY", "ADAPTABILITY" },
            { "TOXIC" },
            learnset({ { 1, "TACKLE" }, { 1, "TAIL_WHIP" }, { 8, "SAND_ATTACK" }, { 15, "QUICK_ATTACK" } }),
            "EEVEE/f0",
            "EEVEE/f0/male/plain"
          ),
          [1] = formEntry(
            statSet(55, 60, 50, 55, 45, 65),
            { "normal" },
            { "ADAPTABILITY" },
            { "TOXIC" },
            learnset({ { 1, "TACKLE" }, { 1, "TAIL_WHIP" }, { 8, "SAND_ATTACK" }, { 15, "QUICK_ATTACK" } }),
            "EEVEE/f1",
            "EEVEE/f1/male/plain"
          ),
        },
      }),
      PICHU = speciesEntry({
        nativeId = 172,
        name = "PICHU",
        growthCurve = "medium_fast",
        genderRatio = 127,
        eggGroups = { "undiscovered", "undiscovered" },
        baseExpYield = 42,
        evYield = statSet(0, 0, 0, 1, 0, 0),
        forms = {
          [0] = formEntry(
            statSet(20, 40, 15, 60, 35, 35),
            { "electric" },
            { "STATIC" },
            { "TOXIC" },
            learnset({ { 1, "TACKLE" } }),
            "PICHU/f0",
            "PICHU/f0/male/plain"
          ),
          [1] = formEntry(
            statSet(20, 40, 15, 60, 35, 35),
            { "electric" },
            { "STATIC" },
            { "TOXIC" },
            learnset({ { 1, "TACKLE" } }),
            "PICHU/f1",
            "PICHU/f1/male/plain"
          ),
        },
      }),
      SHEDINJA = speciesEntry({
        nativeId = 292,
        name = "SHEDINJA",
        growthCurve = "erratic",
        genderRatio = 255,
        eggGroups = { "mineral", "mineral" },
        baseExpYield = 178,
        evYield = statSet(0, 2, 0, 0, 0, 0),
        forms = {
          [0] = formEntry(
            statSet(1, 90, 45, 40, 30, 30),
            { "bug", "ghost" },
            { "WONDER_GUARD" },
            { "TOXIC" },
            learnset({ { 1, "SCRATCH" }, { 1, "HARDEN" } }),
            "SHEDINJA/f0",
            "SHEDINJA/f0/male/plain"
          ),
        },
      }),
      SHAYMIN = speciesEntry({
        nativeId = 492,
        name = "SHAYMIN",
        growthCurve = "medium_slow",
        genderRatio = 255,
        eggGroups = { "legendary", "legendary" },
        baseExpYield = 210,
        evYield = statSet(0, 0, 0, 0, 0, 0),
        forms = {
          [0] = formEntry(
            statSet(100, 100, 100, 100, 100, 100),
            { "grass" },
            { "NATURAL_CURE" },
            { "TOXIC" },
            learnset({ { 1, "TACKLE" } }),
            "SHAYMIN/f0",
            "SHAYMIN/f0/male/plain"
          ),
          [1] = formEntry(
            statSet(100, 103, 75, 120, 120, 80),
            { "grass" },
            { "SERENE_GRACE" },
            { "TOXIC" },
            learnset({ { 1, "TACKLE" } }),
            "SHAYMIN/f1",
            "SHAYMIN/f1/male/plain"
          ),
        },
      }),
      EGG = speciesEntry({
        nativeId = 494,
        name = "EGG",
        growthCurve = "medium_fast",
        genderRatio = 255,
        eggGroups = { "undiscovered", "undiscovered" },
        baseExpYield = 0,
        evYield = statSet(0, 0, 0, 0, 0, 0),
        forms = {
          [0] = formEntry(
            statSet(1, 1, 1, 1, 1, 1),
            { "normal" },
            { "STATIC" },
            { "TOXIC" },
            learnset({ { 1, "TACKLE" } }),
            "EGG/f0",
            "EGG/f0/male/plain"
          ),
        },
      }),
    },
    moves = {
      TACKLE = moveEntry(33, "Tackle", "Charges the foe.", "physical", 35, "normal", 95, 35),
      GROWL = moveEntry(45, "Growl", "Growls to lower attack.", "status", 0, "normal", 100, 40),
      RAZOR_LEAF = moveEntry(75, "Razor Leaf", "Cuts with sharp leaves.", "physical", 55, "grass", 95, 25),
      POISONPOWDER = moveEntry(77, "PoisonPowder", "Scatters poison.", "status", 0, "poison", 75, 35),
      THUNDERBOLT = moveEntry(85, "Thunderbolt", "A strong electric shock.", "special", 95, "electric", 100, 15),
      EARTHQUAKE = moveEntry(89, "Earthquake", "A rumbling quake.", "physical", 100, "ground", 100, 10),
      SYNTHESIS = moveEntry(235, "Synthesis", "Restores HP.", "status", 0, "grass", 100, 5),
      FAKE_OUT = moveEntry(252, "Fake Out", "A quick first-turn strike.", "physical", 40, "normal", 100, 10, 3),
      REFLECT = moveEntry(115, "Reflect", "Raises defense.", "status", 0, "psychic", 100, 20),
      METRONOME = moveEntry(118, "Metronome", "Waggles a finger to call a move.", "status", 0, "normal", 100, 10),
      SCRATCH = moveEntry(10, "Scratch", "Scratches the foe.", "physical", 40, "normal", 100, 35),
      LEER = moveEntry(43, "Leer", "Lowers defense.", "status", 0, "normal", 100, 30),
      WATER_GUN = moveEntry(55, "Water Gun", "Shoots water.", "special", 40, "water", 100, 25),
      TAIL_WHIP = moveEntry(39, "Tail Whip", "Lowers defense.", "status", 0, "normal", 100, 30),
      SAND_ATTACK = moveEntry(28, "Sand Attack", "Lowers accuracy.", "status", 0, "ground", 100, 15),
      QUICK_ATTACK = moveEntry(98, "Quick Attack", "Strikes first.", "physical", 40, "normal", 100, 30, 1),
      HARDEN = moveEntry(106, "Harden", "Raises defense.", "status", 0, "normal", 100, 30),
      BULLET_SEED = moveEntry(331, "Bullet Seed", "Shoots seeds.", "physical", 10, "grass", 100, 30),
      CUT = moveEntry(15, "Cut", "Cuts the foe.", "physical", 50, "normal", 95, 30),
      FLY = moveEntry(19, "Fly", "Flies up, then strikes.", "physical", 90, "flying", 95, 15),
      TOXIC = moveEntry(92, "Toxic", "Badly poisons the foe.", "status", 0, "poison", 85, 10),
      -- The exhausted fallback every battle runtime may project: source
      -- native identity 165 with its ordinary single-foe bracket, so
      -- synthetic sessions can seal and execute it like catalog moves.
      STRUGGLE = moveEntry(165, "Struggle", "Struggles with no PP left.", "physical", 50, "normal", 100, 1),
      -- The fixed Spiky-Ear Pichu gift moveset (retail ROM).
      SWAGGER = moveEntry(207, "Swagger", "Confuses the foe.", "status", 0, "normal", 90, 15),
      SLEEP_TALK = moveEntry(214, "Sleep Talk", "Calls a move while asleep.", "status", 0, "normal", 100, 10),
      PAIN_SPLIT = moveEntry(220, "Pain Split", "Shares HP with the foe.", "status", 0, "normal", 100, 20),
      HELPING_HAND = moveEntry(270, "Helping Hand", "Boosts the ally.", "status", 0, "normal", 100, 20),
      VOLT_TACKLE = moveEntry(344, "Volt Tackle", "The user electrifies.", "physical", 120, "electric", 100, 15),
      U_TURN = moveEntry(369, "U-turn", "Hit and switch.", "physical", 70, "bug", 100, 20),
      LAST_RESORT = moveEntry(387, "Last Resort", "All-out strike.", "physical", 130, "normal", 100, 5, 0, 246),
      WISH = moveEntry(273, "Wish", "Heals the user.", "status", 0, "normal", 100, 10),
    },
    abilities = {
      OVERGROW = abilityEntry(65, "Overgrow"),
      TORRENT = abilityEntry(67, "Torrent"),
      RUN_AWAY = abilityEntry(50, "Run Away"),
      ADAPTABILITY = abilityEntry(91, "Adaptability"),
      WONDER_GUARD = abilityEntry(25, "Wonder Guard"),
      NATURAL_CURE = abilityEntry(30, "Natural Cure"),
      SERENE_GRACE = abilityEntry(32, "Serene Grace"),
      STATIC = abilityEntry(9, "Static"),
    },
    growthCurves = growthTables(),
  }
  assert(MonAssetSchema.assertCatalog(root))
  return root
end

function CatalogFixture.makeItemCatalog()
  local ItemFixture = require("libs.items.tests.item_fixture")
  return ItemFixture.makeCatalog()
end

function CatalogFixture.makeCatalog()
  local Catalog = require("libs.mons.src.MonCatalog")
  return Catalog.new(CatalogFixture.buildAssetRoot(), CatalogFixture.makeItemCatalog())
end

-- A catalog extension carrying the story-gift Togepi species and its
-- Extrasensory move needed by the Day Care gift-egg tests, without changing
-- the shared fixture's key census.
function CatalogFixture.makeTogepiCatalog()
  local Catalog = require("libs.mons.src.MonCatalog")
  local root = CatalogFixture.buildAssetRoot()
  root.species.TOGEPI = speciesEntry({
    nativeId = 175,
    name = "TOGEPI",
    growthCurve = "medium_fast",
    genderRatio = 31,
    eggGroups = { "undiscovered", "undiscovered" },
    baseExpYield = 40,
    evYield = statSet(0, 0, 0, 0, 0, 1),
    forms = {
      [0] = formEntry(
        statSet(35, 20, 65, 20, 40, 65),
        { "normal" },
        { "SERENE_GRACE" },
        { "TOXIC" },
        learnset({ { 1, "GROWL" } }),
        "TOGEPI/f0",
        "TOGEPI/f0/male/plain"
      ),
    },
  })
  root.moves.EXTRASENSORY =
    moveEntry(248, "Extrasensory", "Attacks with a strange power.", "special", 80, "psychic", 100, 30)
  assert(MonAssetSchema.assertCatalog(root))
  return Catalog.new(root, CatalogFixture.makeItemCatalog())
end

function CatalogFixture.domainContext(catalog)
  return {
    catalog = catalog,
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  }
end

function CatalogFixture.factoryArgs(seed, catalog)
  local Lcrng = require("libs.mons.src.gen4.Lcrng")
  return {
    catalog = catalog,
    rng = Lcrng.new(seed),
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
    game = "heartgold",
    language = "english",
  }
end

function CatalogFixture.makeFactory(seed, catalog)
  local MonFactory = require("libs.mons.src.gen4.MonFactory")
  return MonFactory.new(CatalogFixture.factoryArgs(seed, catalog))
end

function CatalogFixture.normalRequest(overrides)
  local request = {
    species = "CHIKORITA",
    level = 9,
    form = 0,
    profile = CatalogFixture.profile(),
    ball = "POKE_BALL",
    location = 7,
    terrain = 4,
    date = CatalogFixture.metDate(),
  }
  for key, value in pairs(overrides or {}) do
    request[key] = value
  end
  return request
end

function CatalogFixture.toHex(data)
  local parts = {}
  for index = 1, #data do
    parts[#parts + 1] = string.format("%02x", string.byte(data, index))
  end
  return table.concat(parts)
end

function CatalogFixture.fromHex(text)
  assert(#text % 2 == 0, "hex text must carry whole bytes")
  local parts = {}
  for index = 1, #text, 2 do
    parts[#parts + 1] = string.char(tonumber(text:sub(index, index + 1), 16))
  end
  return table.concat(parts)
end

return CatalogFixture
