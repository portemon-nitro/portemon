-- Synthetic item catalog root for domain tests. The root satisfies the
-- generated item catalog contract without touching ROM data: every source
-- native identity 0..536 resolves exactly once across all eight pockets, and
-- only the domain-known keys carry meaningful metadata. Shared by the item
-- package tests and the mon package tests that construct catalogs.

local ItemAssetSchema = require("libs.assets.src.ItemAssetSchema")

local ItemFixture = {}

ItemFixture.POCKET_KEYS = {
  "items",
  "medicine",
  "balls",
  "tmhm",
  "berries",
  "mail",
  "battle_items",
  "key_items",
}

ItemFixture.POCKET_NAMES = {
  items = "Items",
  medicine = "Medicine",
  balls = "Balls",
  tmhm = "TMs & HMs",
  berries = "Berries",
  mail = "Mail",
  battle_items = "Battle Items",
  key_items = "Key Items",
}

-- Meaningful domain-known identities: native id plus the metadata the
-- domain tests assert. Every other identity becomes a deterministic
-- placeholder below.
local KNOWN = {
  NONE = { nativeId = 0, pocket = "items", battlePocket = 0 },
  POKE_BALL = { nativeId = 4, pocket = "balls", isBall = true, battlePocket = 1, battleUseFunc = 1 },
  GREAT_BALL = { nativeId = 3, pocket = "balls", isBall = true, battlePocket = 1, battleUseFunc = 1 },
  LUXURY_BALL = { nativeId = 11, pocket = "balls", isBall = true, battlePocket = 1, battleUseFunc = 1 },
  -- The wild-capture scenario stocks this ball. The synthetic identity
  -- avoids displacing the ITEM_1 placeholder other suites stock; battle capture keys balls by semantic key, so no
  -- behavior depends on it. Production catalogs carry the retail identity.
  MASTER_BALL = { nativeId = 7, pocket = "balls", isBall = true, battlePocket = 1, battleUseFunc = 1 },
  -- Safari-zone captures stock this ball; the synthetic identity
  -- replaces an unreferenced placeholder (production catalogs carry
  -- the retail identity), like the Master Ball entry above.
  SAFARI_BALL = { nativeId = 14, pocket = "balls", isBall = true, battlePocket = 1, battleUseFunc = 1 },
  -- Bug-catching contest captures stock this ball at its retail identity.
  SPORT_BALL = { nativeId = 499, pocket = "balls", isBall = true, battlePocket = 1, battleUseFunc = 1 },
  -- Apricorn and Park balls carry their retail item identities; the boxed
  -- codec projects them onto the BALL_* storage bytes (17-24 and 25).
  FAST_BALL = { nativeId = 492, pocket = "balls", isBall = true, battlePocket = 1, battleUseFunc = 1 },
  PARK_BALL = { nativeId = 500, pocket = "balls", isBall = true, battlePocket = 1, battleUseFunc = 1 },
  SMOKE_BALL = { nativeId = 228, pocket = "items", name = "Smoke Ball", battlePocket = 2, battleUseFunc = 0 },
  -- Retail escape dolls (ITEMATTR_BATTLEUSEFUNC 3): trainer battles refuse
  -- them with the no-stealing message, wild battles consume them to flee.
  POKE_DOLL = { nativeId = 63, pocket = "items", name = "Poke Doll", battlePocket = 2, battleUseFunc = 3 },
  FLUFFY_TAIL = { nativeId = 64, pocket = "items", name = "Fluffy Tail", battlePocket = 2, battleUseFunc = 3 },
  -- Direct in-place field uses (ITEMATTR_FIELDUSEFUNC 19/14): repels arm
  -- the roamer counter, flutes set the encounter flute, honey triggers
  -- Sweet Scent. All carry the party-use byte with no party flags, so the
  -- bag offers USE with no party target.
  REPEL = {
    nativeId = 79,
    pocket = "items",
    battlePocket = 0,
    battleUseFunc = 0,
    fieldUseFunc = 19,
    name = "Repel",
    directUse = { kind = "repel", steps = 100 },
  },
  SUPER_REPEL = {
    nativeId = 76,
    pocket = "items",
    battlePocket = 0,
    battleUseFunc = 0,
    fieldUseFunc = 19,
    name = "Super Repel",
    directUse = { kind = "repel", steps = 200 },
  },
  MAX_REPEL = {
    nativeId = 77,
    pocket = "items",
    battlePocket = 0,
    battleUseFunc = 0,
    fieldUseFunc = 19,
    name = "Max Repel",
    directUse = { kind = "repel", steps = 250 },
  },
  BLACK_FLUTE = {
    nativeId = 68,
    pocket = "items",
    battlePocket = 0,
    battleUseFunc = 0,
    fieldUseFunc = 19,
    name = "Black Flute",
    directUse = { kind = "flute", flute = "black" },
  },
  WHITE_FLUTE = {
    nativeId = 69,
    pocket = "items",
    battlePocket = 0,
    battleUseFunc = 0,
    fieldUseFunc = 19,
    name = "White Flute",
    directUse = { kind = "flute", flute = "white" },
  },
  HONEY = {
    nativeId = 94,
    pocket = "items",
    battlePocket = 0,
    battleUseFunc = 0,
    fieldUseFunc = 14,
    name = "Honey",
    directUse = { kind = "honey" },
  },
  -- Retail embargo exception (battle_bag_menu.c TryUseItem): guard spec
  -- bypasses embargo even though its battle use-function is 0.
  -- The four retail mulches ride the Items pocket: the planter's
  -- restricted Items excursion lists them beside ordinary items.
  GROWTH_MULCH = { nativeId = 95, pocket = "items", battlePocket = 0 },
  DAMP_MULCH = { nativeId = 96, pocket = "items", battlePocket = 0 },
  STABLE_MULCH = { nativeId = 97, pocket = "items", battlePocket = 0 },
  GOOEY_MULCH = { nativeId = 98, pocket = "items", battlePocket = 0 },
  GUARD_SPEC = { nativeId = 55, pocket = "items", name = "Guard Spec.", battlePocket = 2, battleUseFunc = 0 },
  -- Retail battle-only stat serving (battle_system.c battle use): the
  -- X Attack raises one attack stage through battleUse and applies the
  -- source serving mood beside the effect.
  X_ATTACK = {
    nativeId = 57,
    pocket = "items",
    name = "X Attack",
    battlePocket = 2,
    battleUseFunc = 0,
    partyUse = { kind = "deferred", reason = "battle_only", mood = 10 },
    battleUse = {
      cures = { confusion = false, infatuation = false },
      guardSpec = false,
      stages = {
        attack = 1,
        defense = 0,
        specialAttack = 0,
        specialDefense = 0,
        speed = 0,
        accuracy = 0,
        critical = 0,
      },
    },
  },
  POTION = {
    nativeId = 17,
    pocket = "medicine",
    battlePocket = 4,
    battleUseFunc = 2,
    fieldUseFunc = 1,
    name = "Potion",
    partyUse = {
      kind = "medicine",
      cures = {
        sleep = false,
        poison = false,
        burn = false,
        freeze = false,
        paralysis = false,
      },
      restore = { kind = "fixed", amount = 20 },
      revive = "none",
      mood = 0,
    },
  },
  -- Battle PP selection stocks this serving. The synthetic identity
  -- replaces an unreferenced medicine placeholder so per-pocket counts
  -- stay put; production catalogs carry the retail identity.
  ETHER = {
    nativeId = 49,
    pocket = "medicine",
    battlePocket = 4,
    battleUseFunc = 2,
    fieldUseFunc = 1,
    name = "Ether",
    partyUse = { kind = "pp", target = "one", restore = 10, mood = 0 },
  },
  SOOTHE_BELL = { nativeId = 218, pocket = "items", friendshipBoost = true, battlePocket = 0 },
  EXP__SHARE = { nativeId = 61, pocket = "items", battlePocket = 0 },
  AMULET_COIN = {
    nativeId = 223,
    pocket = "items",
    battlePocket = 0,
    heldBehavior = { key = "money_up", params = { nativeId = 223, holdEffect = 58 } },
  },
  LUCK_INCENSE = {
    nativeId = 319,
    pocket = "items",
    battlePocket = 0,
    heldBehavior = { key = "money_up", params = { nativeId = 319, holdEffect = 58 } },
  },
  TM01 = { nativeId = 328, pocket = "tmhm", tmhmMoveNativeId = 264, battlePocket = 0 },
  HM01 = { nativeId = 420, pocket = "tmhm", tmhmMoveNativeId = 15, isHm = true, canHold = false, battlePocket = 0 },
  CHERI_BERRY = {
    nativeId = 149,
    pocket = "berries",
    battlePocket = 8,
    battleUseFunc = 2,
    fieldUseFunc = 8,
    berryNameSingular = "Cheri Berry",
    berryNamePlural = "Cheri Berries",
    partyUse = {
      kind = "medicine",
      cures = {
        sleep = false,
        poison = false,
        burn = false,
        freeze = false,
        paralysis = true,
      },
      revive = "none",
      mood = 0,
    },
  },
  SITRUS_BERRY = {
    nativeId = 158,
    pocket = "berries",
    battlePocket = 4,
    battleUseFunc = 2,
    fieldUseFunc = 8,
    berryNameSingular = "Sitrus Berry",
    berryNamePlural = "Sitrus Berries",
    partyUse = {
      kind = "medicine",
      cures = {
        sleep = false,
        poison = false,
        burn = false,
        freeze = false,
        paralysis = false,
      },
      restore = { kind = "quarter" },
      revive = "none",
      mood = 0,
    },
  },
  BICYCLE = {
    nativeId = 450,
    pocket = "key_items",
    preventToss = true,
    selectable = true,
    battlePocket = 0,
    fieldUseFunc = 4,
  },
  -- The Route 36 planter key item (retail native 470): registrable,
  -- never tossed, and field-usable with no party target.
  BERRY_POTS = {
    nativeId = 470,
    pocket = "key_items",
    preventToss = true,
    selectable = true,
    battlePocket = 0,
    fieldUseFunc = 24,
  },
  -- The Spiky-Ear Pichu gift hold item (retail ROM): a real
  -- plate identity, carrying the shared plate form effect explicitly
  -- because named records bypass the placeholder plate rule below.
  ZAP_PLATE = { nativeId = 300, pocket = "items", heldFormEffect = "arceus_plate", battlePocket = 0 },
}

local MANUAL_POCKETS = { "items", "medicine", "balls", "mail", "battle_items", "key_items" }

---@param nativeId integer
---@param key string
---@return table<string, unknown>
local function placeholder(nativeId, key)
  local record = {
    nativeId = nativeId,
    price = 0,
    name = key,
    nameIndefinite = "a " .. key,
    namePlural = key .. "s",
    description = key .. " description",
    preventToss = false,
    selectable = false,
    isBall = false,
    isJohtoBall = false,
    friendshipBoost = false,
    icon = key,
    isHm = false,
    canHold = true,
    heldFormEffect = "none",
    partyUse = { kind = "none" },
    -- Synthetic battle-pocket grouping for battle bag tests: all
    -- placeholders appear in the HP/PP battle pocket (bit2) so crowded
    -- pocket paging stays exercisable without ROM data.
    battlePocket = 4,
    -- Retail battle use-function defaults to 0 (battle-only stat items)
    -- for synthetic placeholders; known records override above.
    battleUseFunc = 0,
    -- Retail field use-function defaults to 0 (no field-bag USE) for
    -- synthetic placeholders; known records override above.
    fieldUseFunc = 0,
  }
  if nativeId >= 328 and nativeId <= 427 then
    record.pocket = "tmhm"
    record.tmhmMoveNativeId = 1
    record.partyUse = { kind = "machine" }
    record.fieldUseFunc = 6
    if nativeId >= 420 then
      record.isHm = true
      record.canHold = false
    end
  elseif nativeId >= 149 and nativeId <= 212 then
    record.pocket = "berries"
    record.berryNameSingular = key .. " singular"
    record.berryNamePlural = key .. " plural"
  else
    record.pocket = MANUAL_POCKETS[(nativeId % #MANUAL_POCKETS) + 1]
    if record.pocket == "key_items" or record.pocket == "mail" then
      record.canHold = false
    end
  end
  if nativeId == 112 then
    record.pocket = "items"
    record.canHold = true
    record.heldFormEffect = "griseous_orb"
  elseif nativeId >= 298 and nativeId <= 313 then
    record.pocket = "items"
    record.canHold = true
    record.heldFormEffect = "arceus_plate"
  end
  return record
end

function ItemFixture.buildAssetRoot()
  local byNativeId = {}
  for key, known in pairs(KNOWN) do
    byNativeId[known.nativeId] = key
  end
  local items = {}
  for nativeId = 0, 536 do
    local key = byNativeId[nativeId]
    if key ~= nil then
      local known = KNOWN[key]
      local record = {
        nativeId = nativeId,
        price = known.price or 0,
        name = known.name or key,
        nameIndefinite = "a " .. (known.name or key),
        namePlural = (known.name or key) .. "s",
        description = (known.name or key) .. " description",
        pocket = known.pocket,
        battlePocket = known.battlePocket or 0,
        battleUseFunc = known.battleUseFunc or 0,
        fieldUseFunc = known.fieldUseFunc or 0,
        directUse = known.directUse,
        preventToss = known.preventToss or false,
        selectable = known.selectable or false,
        isBall = known.isBall or false,
        isJohtoBall = known.isJohtoBall or (known.isBall == true and nativeId >= 492 and nativeId <= 500),
        friendshipBoost = known.friendshipBoost or false,
        icon = key,
        isHm = known.isHm or false,
        canHold = known.canHold,
        heldFormEffect = known.heldFormEffect or "none",
        heldBehavior = known.heldBehavior,
        partyUse = known.partyUse or { kind = "none" },
        battleUse = known.battleUse,
      }
      if record.canHold == nil then
        record.canHold = known.pocket ~= "key_items" and known.pocket ~= "mail"
      end
      if known.pocket == "tmhm" then
        record.fieldUseFunc = 6
        record.tmhmMoveNativeId = known.tmhmMoveNativeId
        record.partyUse = { kind = "machine" }
      end
      if known.pocket == "berries" then
        record.berryNameSingular = known.berryNameSingular
        record.berryNamePlural = known.berryNamePlural
      end
      items[key] = record
    else
      items["ITEM_" .. nativeId] = placeholder(nativeId, "ITEM_" .. nativeId)
    end
  end
  local pockets = {
    items = { nativeId = 0, capacity = 165, maxQuantity = 999, ordering = "manual" },
    medicine = { nativeId = 1, capacity = 40, maxQuantity = 999, ordering = "manual" },
    balls = { nativeId = 2, capacity = 24, maxQuantity = 999, ordering = "manual" },
    tmhm = { nativeId = 3, capacity = 101, maxQuantity = 99, ordering = "native_id" },
    berries = { nativeId = 4, capacity = 64, maxQuantity = 999, ordering = "native_id" },
    mail = { nativeId = 5, capacity = 12, maxQuantity = 999, ordering = "manual" },
    battle_items = { nativeId = 6, capacity = 30, maxQuantity = 999, ordering = "manual" },
    key_items = { nativeId = 7, capacity = 50, maxQuantity = 999, ordering = "manual" },
  }
  return {
    schema = ItemAssetSchema.CATALOG_SCHEMA,
    version = { id = "heartgold", language = "en" },
    items = items,
    pockets = pockets,
    pocketNames = ItemFixture.POCKET_NAMES,
  }
end

function ItemFixture.makeCatalog()
  local ItemCatalog = require("libs.items.src.ItemCatalog")
  return ItemCatalog.new(ItemFixture.buildAssetRoot())
end

return ItemFixture
