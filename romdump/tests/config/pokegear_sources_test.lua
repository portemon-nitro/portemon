-- Producer Mom gift vectors: the normal purchases and resistance-berry
-- choices behind src/mom_gift.c (sGiftNormalTable order with exact
-- thresholds and costs, sGiftBerryTable order as Occa through Chilan).
-- Pure data and pure functions; no I/O and no runtime imports.

local Assert = require("tests.support.Assert")

local T = {
  tests = {},
}

local EXPECTED_PURCHASES = {
  { sourceIndex = 0, nativeItemId = 26, threshold = 900, cost = 600 },
  { sourceIndex = 1, nativeItemId = 79, threshold = 4000, cost = 270 },
  { sourceIndex = 2, nativeItemId = 26, threshold = 7000, cost = 600 },
  { sourceIndex = 3, nativeItemId = 251, threshold = 10000, cost = 100 },
  { sourceIndex = 4, nativeItemId = 81, threshold = 15000, cost = 3000 },
  { sourceIndex = 5, nativeItemId = 25, threshold = 19000, cost = 900 },
  { sourceIndex = 6, nativeItemId = 287, threshold = 30000, cost = 200 },
  { sourceIndex = 7, nativeItemId = 266, threshold = 40000, cost = 200 },
  { sourceIndex = 8, nativeItemId = 275, threshold = 50000, cost = 200 },
}

-- sGiftBerryTable is ITEM_OCCA_BERRY through ITEM_CHILAN_BERRY, native
-- identities 184 through 200 in source order.
local EXPECTED_BERRY_IDS = {
  184,
  185,
  186,
  187,
  188,
  189,
  190,
  191,
  192,
  193,
  194,
  195,
  196,
  197,
  198,
  199,
  200,
}

local function sources()
  return require("romdump.src.config.PokegearSources")
end

function T.tests.mom_purchases_match_the_source_gift_tables()
  local PokegearSources = sources()
  Assert.equal(#PokegearSources.momPurchases, 9, "Mom keeps nine normal purchases")
  for index, expected in ipairs(EXPECTED_PURCHASES) do
    local entry = PokegearSources.momPurchases[index]
    Assert.deepEqual(entry, expected, "normal purchase " .. (index - 1) .. " keeps its source identity and exact costs")
  end
  Assert.deepEqual(
    PokegearSources.momBerryItemIds,
    EXPECTED_BERRY_IDS,
    "Mom berries are the seventeen resistance berries, Occa through Chilan"
  )
end

function T.tests.mom_purchase_records_preserve_source_order_and_costs()
  local PokegearSources = sources()
  local records = PokegearSources.momPurchaseRecords("heartgold")
  Assert.equal(#records, 26, "the compiled Mom gift vectors stay complete")
  for index = 1, 9 do
    local record = records[index]
    local expected = EXPECTED_PURCHASES[index]
    Assert.equal(record.kind, "purchase", "record " .. index .. " is a normal purchase")
    Assert.equal(record.sourceIndex, expected.sourceIndex, "purchase order follows the source table")
    Assert.equal(record.nativeItemId, expected.nativeItemId, "purchase keeps its source item identity")
    Assert.equal(record.threshold, expected.threshold, "purchase keeps its source threshold")
    Assert.equal(record.cost, expected.cost, "purchase keeps its source cost")
  end
  for index = 10, 26 do
    local record = records[index]
    Assert.equal(record.kind, "berry", "record " .. index .. " is a berry fallback choice")
    Assert.equal(record.sourceIndex, index - 10, "berry order follows the source table")
    Assert.equal(
      record.nativeItemId,
      EXPECTED_BERRY_IDS[index - 9],
      "berry keeps its source resistance-berry identity"
    )
    Assert.equal(record.threshold, 0, "berries carry no purchase threshold")
    Assert.equal(record.cost, 100, "berries keep their source cost")
  end
end

return T
