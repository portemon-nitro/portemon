-- Coordinates HGSS shop sessions over the canonical profile, Bag service,
-- and a copied MartSave bucket. No UI, disk, or event ownership lives here.

local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local CivilDate = require("libs.hgss.src.field.CivilDate")
local PlayerData = require("libs.hgss.src.save.PlayerData")
local MartSave = require("libs.hgss.src.save.MartSave")
local Friendship = require("libs.mons.src.gen4.Friendship")

---@class MartService
---@field private _profile table<string, unknown>
---@field private _bag HgssBagService
---@field private _items ItemCatalog
---@field private _catalog table<string, unknown>
---@field private _bucket table<string, unknown>
---@field private _revision integer
---@field private _active table<string, unknown>?
---@field private _date table<string, unknown>?
local MartService = {}
MartService.__index = MartService

local MAX_STOCK_ENTRIES = 254
local function copy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = copy(child)
  end
  return result
end

local function integer(value, minimum, maximum)
  return type(value) == "number"
    and value == value
    and value ~= math.huge
    and value ~= -math.huge
    and value % 1 == 0
    and value >= minimum
    and value <= maximum
end

local function checkArray(value, maximum, what)
  assert(type(value) == "table", what .. " must be an array")
  local count = #value
  assert(count <= maximum, what .. " is too long")
  return count
end

local function bit(mask, index)
  return math.floor(mask / (2 ^ index)) % 2 == 1
end

local function setBit(mask, index)
  return bit(mask, index) and mask or mask + 2 ^ index
end

local JUICE_MIX_THRESHOLD = 100
local JUICE_PRESET_PRICE = 250
local JUICE_MOOD_ADJUSTMENT = 20

local function sameValue(left, right)
  if left == right then
    return true
  end
  if type(left) ~= "table" or type(right) ~= "table" then
    return false
  end
  for key, value in pairs(left) do
    if not sameValue(value, right[key]) then
      return false
    end
  end
  for key in pairs(right) do
    if left[key] == nil then
      return false
    end
  end
  return true
end

local function ageJuiceSteps(juice, count)
  local total = juice.ageRemainder + count
  if total >= JUICE_MIX_THRESHOLD then
    local gained = math.floor(total / JUICE_MIX_THRESHOLD)
    juice.mildness = math.min(255, juice.mildness + gained)
    juice.ageRemainder = total % JUICE_MIX_THRESHOLD
  else
    juice.ageRemainder = total
  end
end

local function juiceNotice(mixState)
  if mixState == 2 then
    return "fresh"
  end
  if mixState == 3 then
    return "revised"
  end
  return nil
end

local function publishApricornCandidate(service, candidate)
  service._bucket = candidate
  service._revision = service._revision + 1
end

local function popcount(mask)
  local count = 0
  while mask > 0 do
    count = count + mask % 2
    mask = math.floor(mask / 2)
  end
  return count
end

local function validateStock(stock, itemCatalog, catalog)
  assert(type(stock) == "table" and type(stock.key) == "string" and stock.key ~= "", "mart stock key is required")
  local modes = {
    items = { currency = "money", quantityMode = "multiple", target = { bag = true } },
    seals = { currency = "money", quantityMode = "multiple", target = { seal = true } },
    legacy_decorations = { currency = "money", quantityMode = "single", target = { unavailable = true } },
    athlete_items = { currency = "athlete_points", quantityMode = "single", target = { bag = true, apricorn = true } },
    athlete_cards = { currency = "athlete_points", quantityMode = "single", target = { card = true } },
  }
  local mode = modes[stock.presentationKind]
  assert(
    mode and mode.currency == stock.currency and mode.quantityMode == stock.quantityMode,
    "mart stock presentation, currency and quantity mode are incompatible"
  )
  assert(stock.bonusPolicy == "none" or stock.bonusPolicy == "premier_ball", "mart stock bonus policy is invalid")
  assert(stock.bonusPolicy ~= "premier_ball" or stock.currency == "money", "Premier Ball bonus requires money stock")
  local entryCount = checkArray(stock.entries, MAX_STOCK_ENTRIES, "mart stock entries")
  local result, seen = copy(stock), {}
  result.entries = {}
  for index = 1, entryCount do
    local entry = stock.entries[index]
    assert(
      type(entry) == "table" and type(entry.key) == "string" and entry.key ~= "" and not seen[entry.key],
      "mart stock entry keys must be unique"
    )
    seen[entry.key] = true
    assert(type(entry.displayItemKey) == "string", "mart display item key is required")
    itemCatalog:item(entry.displayItemKey)
    assert(integer(entry.unitPrice, 0, 999999), "mart entry price is invalid")
    assert(type(entry.description) == "table", "mart description is invalid")
    assert(
      entry.description.kind == "item"
        or (entry.description.kind == "literal" and type(entry.description.value) == "string"),
      "mart description is invalid"
    )
    assert(
      type(entry.destination) == "table" and mode.target[entry.destination.kind],
      "mart stock destination is incompatible"
    )
    assert(type(entry.destination.key) == "string" and entry.destination.key ~= "", "mart destination key is invalid")
    if entry.destination.kind == "bag" then
      itemCatalog:item(entry.destination.key)
    elseif entry.destination.kind == "apricorn" then
      assert(catalog.apricorns[entry.destination.key] ~= nil, "unknown Apricorn key")
    elseif entry.destination.kind == "seal" then
      assert(catalog.seals[entry.destination.key] ~= nil, "unknown seal key")
    elseif entry.destination.kind == "card" then
      assert(catalog.cards[entry.destination.key] ~= nil, "unknown Data Card key")
    elseif entry.destination.kind == "unavailable" then
      assert(catalog.decorations[entry.destination.key] ~= nil, "unknown decoration key")
    end
    local restriction = entry.restriction or { kind = "none" }
    assert(
      restriction.kind == "none" or restriction.kind == "daily_slot" or restriction.kind == "owned_card",
      "mart restriction is invalid"
    )
    if restriction.kind == "daily_slot" then
      assert(integer(restriction.slot, 0, 11), "mart daily slot is invalid")
    elseif restriction.kind == "owned_card" then
      assert(
        entry.destination.kind == "card" and restriction.key == entry.destination.key,
        "owned-card restriction must match its destination"
      )
    end
    if entry.capacityProbe ~= nil then
      assert(
        entry.destination.kind == "card" and entry.capacityProbe.kind == "bag",
        "only Data Cards use a Bag capacity probe"
      )
      itemCatalog:item(entry.capacityProbe.key)
    end
    if entry.destination.kind == "card" then
      assert(
        restriction.kind == "owned_card" and restriction.key == entry.destination.key,
        "Data Card entries require a matching ownership restriction"
      )
      assert(entry.capacityProbe ~= nil, "Data Card entries require the source Bag capacity probe")
    end
    result.entries[index] = copy(entry)
    result.entries[index].restriction = copy(restriction)
  end
  return result
end

local function sealEquipped(bucket, sealKey)
  local count = 0
  for _, capsule in ipairs(bucket.sealCase.capsules) do
    for _, placed in ipairs(capsule) do
      if placed.key == sealKey then
        count = count + 1
      end
    end
  end
  return count
end

local function sealCount(bucket, sealKey)
  return (bucket.sealCase.loose[sealKey] or 0) + sealEquipped(bucket, sealKey)
end

local function modifyBucket(bucket, entry, quantity, currency, total, catalog)
  local candidate = copy(bucket)
  if currency == "athlete_points" then
    candidate.athletePoints = candidate.athletePoints - total
  end
  candidate.statistics.currencySpent = math.min(999999999, candidate.statistics.currencySpent + total)
  local target = entry.destination
  if target.kind == "apricorn" then
    candidate.apricorns[target.key] = (candidate.apricorns[target.key] or 0) + quantity
  elseif target.kind == "seal" then
    candidate.sealCase.loose[target.key] = (candidate.sealCase.loose[target.key] or 0) + quantity
  elseif target.kind == "card" then
    local card = assert(catalog.cards[target.key], "Data Card metadata exists").ownershipIndex
    assert(
      type(card) == "number" and card % 1 == 0 and card >= 0 and card <= 26,
      "Data Card ownership index is required"
    )
    candidate.ownedDataCardsMask = setBit(candidate.ownedDataCardsMask, card)
  end
  if entry.restriction.kind == "daily_slot" then
    candidate.dailyPurchasedMask = setBit(candidate.dailyPurchasedMask, entry.restriction.slot)
  end
  return candidate
end

local sessionMethods = {}

---@param options table<string, unknown>
---@return MartService
function MartService.new(options)
  assert(type(options) == "table" and type(options.profile) == "table", "MartService requires the canonical profile")
  assert(
    type(options.bag) == "table" and type(options.bag.prepareInventoryChanges) == "function",
    "MartService requires HgssBagService"
  )
  assert(
    type(options.itemCatalog) == "table" and type(options.catalog) == "table",
    "MartService requires both catalogs"
  )
  assert(type(options.bucket) == "table", "MartService requires the persisted mart bucket")
  local bucket = options.bucket
  if bucket.schema == MartSave.LEGACY_V1_SCHEMA or bucket.schema == MartSave.LEGACY_V2_SCHEMA then
    local migrated, migrationError
    if bucket.schema == MartSave.LEGACY_V1_SCHEMA then
      local v2, v1Error = MartSave.migrateV1(bucket, options.catalog)
      if not v2 then
        error(v1Error, 0)
      end
      migrated, migrationError = MartSave.migrateV2(v2, options.catalog)
    else
      migrated, migrationError = MartSave.migrateV2(bucket, options.catalog)
    end
    if not migrated then
      error(migrationError, 0)
    end
    bucket = migrated
  else
    local validated, validationError = MartSave.validate(bucket, options.catalog)
    if not validated then
      error(validationError, 0)
    end
    bucket = validated
  end
  return setmetatable({
    _profile = options.profile,
    _bag = options.bag,
    _items = options.itemCatalog,
    _catalog = options.catalog,
    _bucket = bucket,
    _revision = 0,
    _active = nil,
    _date = nil,
  }, MartService)
end

function MartService:capture()
  return copy(self._bucket)
end

local function requireApricorn(self, key)
  assert(type(key) == "string" and self._catalog.apricorns[key] ~= nil, "unknown Apricorn key")
end

function MartService:apricornQuantity(key)
  requireApricorn(self, key)
  return self._bucket.apricorns[key] or 0
end

function MartService:apricornTotal()
  local total = 0
  for _, quantity in pairs(self._bucket.apricorns) do
    total = total + quantity
  end
  return total
end

function MartService:tryGiveApricorn(key, quantity)
  requireApricorn(self, key)
  assert(integer(quantity, 1, 99), "Apricorn quantity must be an integer from 1 to 99")
  local current = self._bucket.apricorns[key] or 0
  if current + quantity > 99 then
    return false
  end
  local candidate = copy(self._bucket)
  candidate.apricorns[key] = current + quantity
  publishApricornCandidate(self, candidate)
  return true
end

function MartService:tryTakeApricorn(key, quantity)
  requireApricorn(self, key)
  assert(integer(quantity, 1, 99), "Apricorn quantity must be an integer from 1 to 99")
  local current = self._bucket.apricorns[key] or 0
  if current < quantity then
    return false
  end
  local candidate = copy(self._bucket)
  local remaining = current - quantity
  candidate.apricorns[key] = remaining > 0 and remaining or nil
  publishApricornCandidate(self, candidate)
  return true
end

local function requireTreeIndex(index)
  assert(integer(index, 0, 30), "tree index must be an integer from 0 to 30")
end

function MartService:treeAvailable(index)
  requireTreeIndex(index)
  return not bit(self._bucket.apricornHarvestedMask, index)
end

function MartService:depleteTree(index)
  requireTreeIndex(index)
  local mask = self._bucket.apricornHarvestedMask
  if bit(mask, index) then
    return false
  end
  local candidate = copy(self._bucket)
  candidate.apricornHarvestedMask = setBit(mask, index)
  publishApricornCandidate(self, candidate)
  return true
end

function MartService:pendingKurt()
  return copy(self._bucket.kurtOrder)
end

function MartService:submitKurt(key, quantity)
  requireApricorn(self, key)
  assert(integer(quantity, 1, 99), "Kurt quantity must be an integer from 1 to 99")
  if self._bucket.kurtOrder or (self._bucket.apricorns[key] or 0) < quantity then
    return false
  end
  local candidate = copy(self._bucket)
  local remaining = candidate.apricorns[key] - quantity
  candidate.apricorns[key] = remaining > 0 and remaining or nil
  candidate.kurtOrder = { apricornKey = key, quantity = quantity }
  publishApricornCandidate(self, candidate)
  return true
end

function MartService:clearKurt()
  if self._bucket.kurtOrder == nil then
    return false
  end
  local candidate = copy(self._bucket)
  candidate.kurtOrder = nil
  publishApricornCandidate(self, candidate)
  return true
end

-- Aprijuice mixer ownership: queued Apricorns draw this bucket's stock
-- once, blending and aging advance only through admitted step and day
-- feeds, and feeding stages the party row together with the serving
-- consumption. A live shop session refuses competing stock mutations
-- instead of letting either side publish a stale snapshot.
local function juiceBusy(service)
  return service._active ~= nil and not service._active.closed
end

local function zeroJuiceRow()
  return { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }
end

-- The detached mixer snapshot: queue, flavors, mildness, servings,
-- persisted timers and completion discriminator, current mutation
-- revision, pending completion notice, and the blend step threshold.
---@return { queue: string[], queueCapacity: integer, queueRemaining: integer, flavors: table<string, integer>, mildness: integer, servings: integer, mixProgress: integer, mixState: integer, ageRemainder: integer, revision: integer, notice: string?, mixThreshold: integer }
function MartService:aprijuiceState()
  local juice = self._bucket.aprijuice
  return {
    queue = copy(juice.queue),
    queueCapacity = Aprijuice.QUEUE_CAPACITY,
    queueRemaining = Aprijuice.QUEUE_CAPACITY - #juice.queue,
    flavors = copy(juice.flavors),
    mildness = juice.mildness,
    servings = juice.servings,
    mixProgress = juice.mixProgress,
    mixState = juice.mixState,
    ageRemainder = juice.ageRemainder,
    revision = self._revision,
    notice = juiceNotice(juice.mixState),
    mixThreshold = JUICE_MIX_THRESHOLD,
  }
end

-- Explicitly dismisses a pending blend completion notice at the recorded
-- revision. Refusal leaves the acknowledgement state and every owner
-- untouched; a repeated or stale revision never clears a newer notice.
---@param expectedRevision integer
---@return boolean
function MartService:acknowledgeAprijuiceCompletion(expectedRevision)
  assert(integer(expectedRevision, 0, 4294967295), "juice completion requires a non-negative integer revision")
  if juiceBusy(self) then
    return false
  end
  if expectedRevision ~= self._revision then
    return false
  end
  if juiceNotice(self._bucket.aprijuice.mixState) == nil then
    return false
  end
  local candidate = copy(self._bucket)
  candidate.aprijuice.mixState = 1
  publishApricornCandidate(self, candidate)
  return true
end

-- Queues one Apricorn for blending, drawing exactly one stock unit in the
-- same candidate. Refuses a sixth queued Apricorn, absent stock, any queue
-- attempt during a live shop session or at a stale revision, all without a
-- write.
---@param key string
---@param expectedRevision integer?
---@return boolean
function MartService:queueApricornForJuice(key, expectedRevision)
  requireApricorn(self, key)
  if expectedRevision ~= nil then
    assert(integer(expectedRevision, 0, 4294967295), "juice queue revision must be a non-negative integer")
    if expectedRevision ~= self._revision then
      return false
    end
  end
  if juiceBusy(self) then
    return false
  end
  local juice = self._bucket.aprijuice
  local current = self._bucket.apricorns[key] or 0
  if current < 1 or #juice.queue >= Aprijuice.QUEUE_CAPACITY then
    return false
  end
  local candidate = copy(self._bucket)
  local remaining = current - 1
  candidate.apricorns[key] = remaining > 0 and remaining or nil
  candidate.aprijuice.queue[#candidate.aprijuice.queue + 1] = key
  candidate.aprijuice.mixProgress = 0
  if candidate.aprijuice.servings == 0 then
    candidate.aprijuice.ageRemainder = 0
  end
  publishApricornCandidate(self, candidate)
  return true
end

-- Advances the mixer by admitted walked steps exactly once: the aging
-- remainder advances through the crossing step before a queued mix
-- reaching one hundred steps blends into three servings, then any
-- remaining steps age the finished drink. The native completion
-- discriminator records whether the blend was fresh or revised.
---@param count integer non-negative admitted step count
function MartService:noteAprijuiceSteps(count)
  assert(integer(count, 0, 4294967295), "juice steps must be a non-negative integer")
  if count == 0 then
    return
  end
  local juice = self._bucket.aprijuice
  local mixing = #juice.queue > 0
  if not mixing and juice.servings == 0 then
    return
  end
  local candidate = copy(self._bucket)
  local nextJuice = candidate.aprijuice
  local remaining = count
  if mixing then
    local toBlend = math.max(1, JUICE_MIX_THRESHOLD - nextJuice.mixProgress)
    if remaining < toBlend then
      ageJuiceSteps(nextJuice, remaining)
      nextJuice.mixProgress = nextJuice.mixProgress + remaining
      publishApricornCandidate(self, candidate)
      return
    end
    ageJuiceSteps(nextJuice, toBlend)
    nextJuice.mixProgress = JUICE_MIX_THRESHOLD
    nextJuice.mixState = nextJuice.servings > 0 and 3 or 2
    local blended = Aprijuice.mix(nextJuice)
    nextJuice.flavors = blended.flavors
    nextJuice.mildness = blended.mildness
    nextJuice.servings = blended.servings
    nextJuice.queue = {}
    nextJuice.mixProgress = 0
    remaining = remaining - toBlend
  end
  if remaining > 0 then
    ageJuiceSteps(nextJuice, remaining)
  end
  publishApricornCandidate(self, candidate)
end

-- Ages the juice by whole elapsed days at ten mildness per day, capped at
-- the source byte maximum. A penalized clock never ages, and an empty
-- mixer ignores the feed entirely.
---@param days integer non-negative elapsed days
---@param penalty boolean whether the source clock penalty applies
function MartService:ageAprijuiceDays(days, penalty)
  assert(integer(days, 0, 4294967295), "juice days must be a non-negative integer")
  assert(type(penalty) == "boolean", "juice aging requires the explicit clock penalty")
  if penalty or days == 0 or self._bucket.aprijuice.servings == 0 then
    return
  end
  local candidate = copy(self._bucket)
  candidate.aprijuice.mildness = math.min(255, candidate.aprijuice.mildness + days * 10)
  publishApricornCandidate(self, candidate)
end

-- The source record behind one juice index: a preset (0..4) or the
-- player's own juice (8, only while servings remain). Stored link records
-- and every other index have no solo offer.
---@param index integer
---@return { fanCount: integer, mildness: integer, flavors: table<string, integer> }?
function MartService:aprijuiceOffer(index)
  if type(index) == "number" and index % 1 == 0 and index >= 0 and index < Aprijuice.PRESET_COUNT then
    return Aprijuice.preset(index)
  end
  if index == Aprijuice.OWN_INDEX and self._bucket.aprijuice.servings > 0 then
    return {
      fanCount = 0,
      mildness = self._bucket.aprijuice.mildness,
      flavors = copy(self._bucket.aprijuice.flavors),
    }
  end
  return nil
end

-- Stages one consumed juice serving against the live party: validates
-- the live offer, slot, revision, and egg state, computes the detached
-- modifiers, adjusts the recipient mood within the supported signed
-- range, and prepares the party row replacement. Returns nil without
-- mutating any owner on refusal.
---@param service MartService
---@param index integer preset or own juice index
---@param slot0 integer zero-based party slot
---@param expectedPartyRevision integer
---@param monService table<string, unknown> the live mon service
---@return { modifiers: table<string, integer>, preparation: PartyPreparation }?
local function prepareJuiceConsumption(service, index, slot0, expectedPartyRevision, monService)
  assert(type(monService) == "table", "feeding requires the mon service")
  assert(type(monService.partyCount) == "function", "feeding reads the party count")
  assert(type(monService.partyMon) == "function", "feeding reads the party slot")
  assert(type(monService.partyRevision) == "function", "feeding checks the party revision")
  assert(type(monService.preparePartyBatch) == "function", "feeding stages through the mon service")
  if juiceBusy(service) then
    return nil
  end
  local offer = service:aprijuiceOffer(index)
  if offer == nil then
    return nil
  end
  if type(slot0) ~= "number" or slot0 % 1 ~= 0 or slot0 < 0 or slot0 >= monService:partyCount() then
    return nil
  end
  if expectedPartyRevision ~= monService:partyRevision() then
    return nil
  end
  local mon = monService:partyMon(slot0)
  if mon.isEgg == true then
    return nil
  end
  local modifiers = Aprijuice.modifiers(offer)
  mon.mood = Friendship.applyMood(mon.mood, JUICE_MOOD_ADJUSTMENT)
  local preparation = monService:preparePartyBatch(expectedPartyRevision, {
    { slot = slot0, mon = mon, aprijuice = modifiers },
  }, {})
  if preparation == nil or not preparation.isCurrent() then
    return nil
  end
  return { modifiers = modifiers, preparation = preparation }
end

-- Feeds one juice index to one party slot: the native modifiers overwrite
-- the slot's custody row and the recipient mood rises by the bounded
-- serving adjustment. The player's own juice consumes exactly one serving
-- in the same synchronous publication (the last serving clears flavors,
-- mildness, and timers while any pending queue survives). Trusted preset
-- feeding never touches the own mixer or the wallet; paid supplier
-- purchases use their own guarded transaction. Every refusal writes nothing.
---@param index integer preset or own juice index
---@param slot0 integer zero-based party slot
---@param expectedPartyRevision integer
---@param monService table<string, unknown> the live mon service
---@param expectedMixerRevision integer?
---@return { aprijuice: table<string, integer>, servings: integer }|false
function MartService:feedAprijuice(index, slot0, expectedPartyRevision, monService, expectedMixerRevision)
  if expectedMixerRevision ~= nil then
    assert(integer(expectedMixerRevision, 0, 4294967295), "juice feed revision must be a non-negative integer")
    if expectedMixerRevision ~= self._revision then
      return false
    end
  end
  local staged = prepareJuiceConsumption(self, index, slot0, expectedPartyRevision, monService)
  if staged == nil then
    return false
  end
  local candidate = copy(self._bucket)
  if index == Aprijuice.OWN_INDEX then
    candidate.aprijuice.servings = candidate.aprijuice.servings - 1
    if candidate.aprijuice.servings == 0 then
      candidate.aprijuice.flavors = zeroJuiceRow()
      candidate.aprijuice.mildness = 0
      candidate.aprijuice.mixProgress = 0
      candidate.aprijuice.ageRemainder = 0
    end
  end
  if not staged.preparation.isCurrent() then
    return false
  end
  staged.preparation.publish()
  publishApricornCandidate(self, candidate)
  return { aprijuice = copy(staged.modifiers), servings = candidate.aprijuice.servings }
end

-- Quotes one solo paid preset serving without mutating or reserving
-- anything: only an existing preset is offerable, and the flat price and
-- current mixer revision travel with a detached offer record.
---@param index integer
---@return { index: integer, price: integer, revision: integer, offer: { fanCount: integer, mildness: integer, flavors: table<string, integer> } }?
function MartService:quoteAprijuicePurchase(index)
  local offer = Aprijuice.preset(index)
  if offer == nil then
    return nil
  end
  return {
    index = index,
    price = JUICE_PRESET_PRICE,
    revision = self._revision,
    offer = offer,
  }
end

-- Purchases one quoted solo preset serving: validates the quote against
-- the live revision, authoritative preset and price, then stages the
-- recipient together with the wallet debit. A successful purchase charges
-- once, publishes the party and advances the service revision while
-- leaving the own mixer and stock untouched; every refusal writes nothing.
---@param index integer
---@param slot0 integer zero-based party slot
---@param expectedPartyRevision integer
---@param quote { index: integer, price: integer, revision: integer, offer: table<string, unknown> }
---@param monService table<string, unknown> the live mon service
---@return { aprijuice: table<string, integer>, servings: integer, charged: integer }|false
function MartService:purchaseAprijuice(index, slot0, expectedPartyRevision, quote, monService)
  if type(quote) ~= "table" or quote.index ~= index or quote.price ~= JUICE_PRESET_PRICE then
    return false
  end
  if quote.revision ~= self._revision then
    return false
  end
  local offer = Aprijuice.preset(index)
  if offer == nil or not sameValue(quote.offer, offer) then
    return false
  end
  local balance = self._profile.money
  assert(integer(balance, 0, PlayerData.MAX_MONEY), "player money must be a valid balance")
  if balance < JUICE_PRESET_PRICE then
    return false
  end
  local staged = prepareJuiceConsumption(self, index, slot0, expectedPartyRevision, monService)
  if staged == nil then
    return false
  end
  if quote.revision ~= self._revision or not staged.preparation.isCurrent() then
    return false
  end
  local candidate = copy(self._bucket)
  staged.preparation.publish()
  self._profile.money = balance - JUICE_PRESET_PRICE
  publishApricornCandidate(self, candidate)
  return { aprijuice = copy(staged.modifiers), servings = candidate.aprijuice.servings, charged = JUICE_PRESET_PRICE }
end

function MartService:processApricornDate(date)
  local ordinal = CivilDate.parts(date)
  local candidate = self._bucket
  local advanced = false
  if ordinal ~= self._bucket.apricornDayOrdinal then
    candidate = copy(self._bucket)
    if self._bucket.apricornDayOrdinal == 0 then
      candidate.apricornDayOrdinal = ordinal
    elseif ordinal > self._bucket.apricornDayOrdinal then
      candidate.apricornDayOrdinal = ordinal
      candidate.apricornHarvestedMask = 0
      advanced = true
    else
      candidate.apricornDayOrdinal = ordinal
    end
    publishApricornCandidate(self, candidate)
  end
  return { dayOrdinal = ordinal, advanced = advanced }
end

function MartService:processDate(date)
  if self._active and not self._active.closed then
    if self._date then
      return copy(self._date)
    end
    return { weekday = 0, dayOrdinal = self._bucket.lastProcessedDay }
  end
  local ordinal, weekday = CivilDate.parts(date)
  local candidate = copy(self._bucket)
  if candidate.lastProcessedDay == 0 then
    candidate.lastProcessedDay = ordinal
  elseif ordinal > candidate.lastProcessedDay then
    candidate.dailyPurchasedMask = 0
    candidate.lastProcessedDay = ordinal
  elseif ordinal < candidate.lastProcessedDay then
    candidate.lastProcessedDay = ordinal
  end
  if
    candidate.lastProcessedDay ~= self._bucket.lastProcessedDay
    or candidate.dailyPurchasedMask ~= self._bucket.dailyPurchasedMask
  then
    self._bucket = candidate
    self._revision = self._revision + 1
  end
  self._date = { weekday = weekday, dayOrdinal = ordinal }
  return copy(self._date)
end

function MartService:athleteAvailable(stock)
  assert(type(stock) == "table" and type(stock.entries) == "table", "resolved athlete stock is required")
  return #stock.entries > popcount(self._bucket.dailyPurchasedMask)
end

function MartService:cardPrefix()
  for index = 0, 26 do
    if not bit(self._bucket.ownedDataCardsMask, index) then
      return index
    end
  end
  return 27
end

-- The Athlete Point wallet: the one saved balance the Pokéathlon Dome prices
-- read. Its script operations take the requested amount as a source u16
-- operand and clamp the result into 0..99999 without wrapping
-- (src/overlay_22.c::ScrCmd_GiveAthletePoints/ScrCmd_TakeAthletePoints and
-- src/pokeathlon/pokeathlon_save.c::PokeathlonSave_AddAthletePoints/
-- PokeathlonSave_SubAthletePoints). A debit hands out no item: the script
-- drives the Bag through its own commands.
local MAX_ATHLETE_POINTS = 99999
local MAX_ATHLETE_AMOUNT = 0xFFFF

MartService.MAX_ATHLETE_POINTS = MAX_ATHLETE_POINTS

---@param amount unknown
---@return integer
local function checkAthleteAmount(amount)
  assert(integer(amount, 0, MAX_ATHLETE_AMOUNT), "an Athlete Point amount must be an unsigned 16-bit source operand")
  return amount
end

-- The settled saved balance, read through the same copy the capture exposes.
---@return integer
function MartService:athletePoints()
  return self._bucket.athletePoints
end

-- Only one owner writes the wallet at a time: a live shop session quotes the
-- balance it opened with, so a direct script write refuses until it closes.
---@param direction "add"|"subtract"
---@param amount integer
---@return boolean whether the balance moved
function MartService:_writeAthletePoints(direction, amount)
  local requested = checkAthleteAmount(amount)
  if self._active ~= nil and not self._active.closed then
    return false
  end
  local current = self._bucket.athletePoints
  local next
  if direction == "add" then
    next = math.min(MAX_ATHLETE_POINTS, current + requested)
  else
    next = math.max(0, current - requested)
  end
  if next == current then
    return false
  end
  local candidate = copy(self._bucket)
  candidate.athletePoints = next
  publishApricornCandidate(self, candidate)
  return true
end

---@param amount integer
---@return boolean
function MartService:giveAthletePoints(amount)
  return self:_writeAthletePoints("add", amount)
end

---@param amount integer
---@return boolean
function MartService:takeAthletePoints(amount)
  return self:_writeAthletePoints("subtract", amount)
end

-- Stages one Athlete Point award against the live wallet, for a caller
-- that must publish the credit together with its own state change: the
-- candidate carries the source saturation at the wallet cap, so a valid
-- award at the cap stages an unchanged bucket instead of refusing. A
-- live shop session refuses the staging outright, and any later wallet
-- write makes the staging stale. Publication is single-use.
---@param amount integer source-width award amount
---@return table<string, unknown>|nil preparation with isCurrent, publish, changed and credited
function MartService:prepareAthletePointsAward(amount)
  local requested = checkAthleteAmount(amount)
  if self._active ~= nil and not self._active.closed then
    return nil
  end
  local current = self._bucket.athletePoints
  local credited = math.min(MAX_ATHLETE_POINTS, current + requested) - current
  local candidate = copy(self._bucket)
  candidate.athletePoints = current + credited
  local expectedRevision = self._revision
  local published = false
  local function isCurrent()
    return not published and self._revision == expectedRevision
  end
  local function publish()
    if published or self._revision ~= expectedRevision then
      return false
    end
    if self._active ~= nil and not self._active.closed then
      return false
    end
    published = true
    self._bucket = candidate
    self._revision = self._revision + 1
    return true
  end
  return {
    isCurrent = isCurrent,
    changed = credited ~= 0,
    credited = credited,
    amount = requested,
    publish = publish,
  }
end

local function ownedCount(service, entry)
  local target = entry.destination
  if target.kind == "bag" then
    return service._bag:quantity(target.key)
  end
  if target.kind == "apricorn" then
    return service._bucket.apricorns[target.key] or 0
  end
  if target.kind == "seal" then
    return sealCount(service._bucket, target.key)
  end
  if target.kind == "card" then
    return service._bag:quantity(entry.displayItemKey)
  end
  return 0
end

local function failure(service, entry, currency, balance)
  local restriction = entry.restriction
  if entry.destination.kind == "unavailable" then
    return "legacy_unavailable"
  end
  if restriction.kind == "daily_slot" and bit(service._bucket.dailyPurchasedMask, restriction.slot) then
    return "bought_today"
  end
  if restriction.kind == "owned_card" then
    local index = assert(service._catalog.cards[restriction.key]).ownershipIndex
    if bit(service._bucket.ownedDataCardsMask, index) then
      return "already_owned"
    end
  end
  if balance < entry.unitPrice then
    return currency == "money" and "insufficient_money" or "insufficient_points"
  end
  return nil
end

local function staticEntry(service, entry)
  local item = service._items:item(entry.displayItemKey)
  return {
    entryKey = entry.key,
    displayItemKey = entry.displayItemKey,
    bindings = { itemName = item.name, pocketName = service._items:pocketName(item.pocket) },
    unitPrice = entry.unitPrice,
    description = copy(entry.description),
    descriptionText = entry.description.kind == "literal" and entry.description.value or item.description,
  }
end

local function copyEntry(entry)
  return {
    entryKey = entry.entryKey,
    displayItemKey = entry.displayItemKey,
    bindings = { itemName = entry.bindings.itemName, pocketName = entry.bindings.pocketName },
    unitPrice = entry.unitPrice,
    description = copy(entry.description),
    descriptionText = entry.descriptionText,
    priceVisible = entry.priceVisible,
    ownedQuantity = entry.ownedQuantity,
    maxQuantity = entry.maxQuantity,
    selectionFailure = entry.selectionFailure,
  }
end

local function ensureProjection(session)
  local generation = session:projectionKey()
  local projection = session.projection
  if projection ~= nil and projection.generation == generation then
    return projection
  end
  local service = session.service
  local balance = session.currency == "money" and service._profile.money or service._bucket.athletePoints
  -- The candidate is fully built before publication, so a failed build
  -- never replaces the last complete projection with partial data.
  local candidate = { generation = generation, balance = balance, entries = {} }
  for index, static in ipairs(session.staticEntries) do
    local entry = session.stock.entries[index]
    local owned = ownedCount(service, entry)
    local selectionFailure = failure(service, entry, session.currency, balance)
    local maximum = session.stock.quantityMode == "single" and 1
      or (entry.unitPrice == 0 and 99 or math.min(99, math.floor(balance / entry.unitPrice)))
    candidate.entries[index] = {
      entryKey = static.entryKey,
      displayItemKey = static.displayItemKey,
      bindings = { itemName = static.bindings.itemName, pocketName = static.bindings.pocketName },
      unitPrice = static.unitPrice,
      description = copy(static.description),
      descriptionText = static.descriptionText,
      priceVisible = selectionFailure ~= "bought_today" and selectionFailure ~= "already_owned",
      ownedQuantity = owned,
      maxQuantity = maximum,
      selectionFailure = selectionFailure,
    }
  end
  session.projection = candidate
  return candidate
end

local function sessionView(session)
  local projection = ensureProjection(session)
  local view = {
    key = session.stock.key,
    currency = session.currency,
    presentationKind = session.stock.presentationKind,
    quantityMode = session.stock.quantityMode,
    balance = projection.balance,
    entries = {},
  }
  for index, entry in ipairs(projection.entries) do
    view.entries[index] = copyEntry(entry)
  end
  return view
end

function MartService:openBuy(stock)
  assert(not self._active or self._active.closed, "a mart session is already active")
  local owned = validateStock(stock, self._items, self._catalog)
  local session = {
    service = self,
    stock = owned,
    currency = owned.currency,
    closed = false,
    bagRevision = self._bag:revision(),
    serviceRevision = self._revision,
    generation = 0,
    projection = nil,
    staticEntries = {},
  }
  for index, entry in ipairs(owned.entries) do
    session.staticEntries[index] = staticEntry(self, entry)
  end
  self._active = session
  return setmetatable(session, { __index = sessionMethods })
end

function sessionMethods:projectionKey()
  assert(not self.closed, "mart session is closed")
  -- The tuple samples every live input behind the dynamic projection:
  -- Bag work, service work, both balances, and the service date identity.
  -- It advances only a session-local generation, so keys never order
  -- across sessions and never authorize a transaction.
  local service = self.service
  local date = service._date
  local money = service._profile.money
  local points = service._bucket.athletePoints
  local bagRevision = service._bag:revision()
  local serviceRevision = service._revision
  local weekday = date ~= nil and date.weekday or -1
  local dayOrdinal = date ~= nil and date.dayOrdinal or service._bucket.lastProcessedDay
  if
    self.keyMoney ~= money
    or self.keyPoints ~= points
    or self.keyBagRevision ~= bagRevision
    or self.keyServiceRevision ~= serviceRevision
    or self.keyWeekday ~= weekday
    or self.keyDay ~= dayOrdinal
  then
    self.keyMoney, self.keyPoints = money, points
    self.keyBagRevision, self.keyServiceRevision = bagRevision, serviceRevision
    self.keyWeekday, self.keyDay = weekday, dayOrdinal
    self.generation = self.generation + 1
  end
  return self.generation
end

function sessionMethods:entryView(index)
  assert(not self.closed, "mart session is closed")
  assert(integer(index, 1, #self.stock.entries), "mart entry index is out of range")
  return copyEntry(ensureProjection(self).entries[index])
end

function sessionMethods:view()
  assert(not self.closed, "mart session is closed")
  if self.stock.key == "sell" then
    return {
      key = "sell",
      currency = "money",
      presentationKind = self.stock.presentationKind,
      quantityMode = self.stock.quantityMode,
      balance = self.service._profile.money,
      entries = {},
    }
  end
  return sessionView(self)
end

local function findEntry(session, entryKey)
  for _, entry in ipairs(session.stock.entries) do
    if entry.key == entryKey then
      return entry
    end
  end
end

local function prepareQuote(session, entry, quantity, selling)
  local service = session.service
  -- A new quote attempt replaces the prior transaction identity even when
  -- its request is rejected.
  session.quote, session.receipt, session.receiptState = nil, nil, nil
  local currency = selling and "money" or session.currency
  local balance = currency == "money" and service._profile.money or service._bucket.athletePoints
  if not integer(quantity, 1, 99) or (not selling and session.stock.quantityMode == "single" and quantity ~= 1) then
    return nil, "invalid_quantity"
  end
  local price, delta = entry.unitPrice, {}
  if selling then
    local definition = service._items:item(entry.itemKey)
    if definition.preventToss == true or math.floor(price / 2) == 0 then
      return nil, "not_sellable"
    end
    price = math.floor(price / 2)
    if service._bag:quantity(entry.itemKey) < quantity then
      return nil, "stale"
    end
    delta[1] = { op = "take", item = entry.itemKey, quantity = quantity }
  else
    local reason = failure(service, entry, currency, balance)
    if reason then
      return nil, reason
    end
    if session.stock.quantityMode == "single" and quantity ~= 1 then
      return nil, "invalid_quantity"
    end
    if quantity * price > balance then
      return nil, currency == "money" and "insufficient_money" or "insufficient_points"
    end
    local target = entry.destination
    if target.kind == "bag" then
      delta[1] = { op = "add", item = target.key, quantity = quantity }
    elseif target.kind == "unavailable" then
      return nil, "legacy_unavailable"
    elseif target.kind == "apricorn" and (service._bucket.apricorns[target.key] or 0) + quantity > 99 then
      return nil, "apricorn_full"
    elseif target.kind == "seal" and sealCount(service._bucket, target.key) + quantity > 99 then
      return nil, "seal_full"
    elseif target.kind == "card" then
      if entry.capacityProbe then
        local probe = service._bag:prepareInventoryChanges(service._bag:revision(), {
          { op = "add", item = entry.capacityProbe.key, quantity = 1 },
        })
        if not probe then
          return nil, "bag_full"
        end
      end
    end
  end
  local bagRevision = service._bag:revision()
  local prepared, reason = service._bag:prepareInventoryChanges(bagRevision, delta)
  if not prepared then
    return nil, reason or "stale"
  end
  if not prepared.isCurrent() then
    return nil, "stale"
  end
  local total = price * quantity
  local nextMoney = service._profile.money
  if currency == "money" then
    nextMoney = selling and math.min(PlayerData.MAX_MONEY, nextMoney + total) or nextMoney - total
  end
  local nextBucket
  if not selling then
    nextBucket = modifyBucket(service._bucket, entry, quantity, currency, total, service._catalog)
  elseif currency == "money" then
    nextBucket = copy(service._bucket)
  end
  local terms = {
    quantity = quantity,
    unitPrice = price,
    total = total,
    currency = currency,
    displayItemKey = entry.displayItemKey,
    -- The receipt message family depends on where the item lands, not on
    -- which balance paid for it: an Apricorn or Data Card bought with
    -- athlete points reads differently from a Bag item bought the same way.
    destinationKind = entry.destination.kind,
    bindings = {
      itemName = service._items:item(entry.displayItemKey).name,
      pocketName = service._items:pocketName(service._items:item(entry.displayItemKey).pocket),
    },
  }
  local token = {}
  session.quote = {
    token = token,
    terms = copy(terms),
    preparation = prepared,
    bagRevision = bagRevision,
    serviceRevision = service._revision,
    balance = balance,
    nextMoney = nextMoney,
    nextBucket = nextBucket,
    entry = entry,
    quantity = quantity,
    total = total,
    selling = selling,
    currency = currency,
  }
  session.receipt = nil
  return token, copy(terms)
end

function sessionMethods:quoteBuy(entryKey, quantity)
  assert(not self.closed and self.stock.key ~= "sell", "mart buy session is closed or invalid")
  local entry = findEntry(self, entryKey)
  assert(entry, "mart entry key does not belong to this session")
  return prepareQuote(self, entry, quantity, false)
end

function MartService:openSell()
  assert(not self._active or self._active.closed, "a mart session is already active")
  local stock = {
    key = "sell",
    currency = "money",
    presentationKind = "items",
    quantityMode = "multiple",
    bonusPolicy = "none",
    entries = {},
  }
  local session = {
    service = self,
    stock = stock,
    currency = "money",
    closed = false,
    bagRevision = self._bag:revision(),
    serviceRevision = self._revision,
    generation = 0,
    projection = nil,
    staticEntries = {},
  }
  self._active = session
  return setmetatable(session, { __index = sessionMethods })
end

function sessionMethods:quoteSell(itemKey, quantity)
  assert(not self.closed and self.stock.key == "sell", "mart sell session is closed or invalid")
  self.service._items:item(itemKey)
  local definition = self.service._items:item(itemKey)
  return prepareQuote(self, {
    key = itemKey,
    itemKey = itemKey,
    displayItemKey = itemKey,
    unitPrice = definition.price,
    destination = { kind = "bag", key = itemKey },
    restriction = { kind = "none" },
  }, quantity, true)
end

function sessionMethods:commit(token)
  assert(not self.closed, "mart session is closed")
  local service, quote = self.service, self.quote
  if quote == nil or token ~= quote.token then
    return nil, "stale"
  end
  if self.receipt and token == quote.token then
    return self.receipt
  end
  if
    quote.serviceRevision ~= service._revision
    or quote.bagRevision ~= service._bag:revision()
    or quote.balance ~= (quote.currency == "money" and service._profile.money or service._bucket.athletePoints)
  then
    return nil, "stale"
  end
  if not quote.preparation.isCurrent() then
    return nil, "stale"
  end
  -- All validation and staging finished above. This synchronous section
  -- publishes the Bag candidate and then its already validated peers.
  quote.preparation.publish()
  service._profile.money = quote.nextMoney
  if quote.nextBucket then
    service._bucket = quote.nextBucket
  end
  service._revision = service._revision + 1
  local bonusEligible = not quote.selling
    and quote.currency == "money"
    and quote.quantity >= 10
    and quote.entry.destination.kind == "bag"
    and quote.entry.destination.key == "POKE_BALL"
    and self.stock.bonusPolicy == "premier_ball"
  self.receipt = { terms = copy(quote.terms) }
  self.receiptState =
    { handle = self.receipt, bonusEligible = bonusEligible, acknowledged = false, bonusGranted = false }
  return self.receipt
end

function sessionMethods:acknowledge(receipt)
  local state = self.receiptState
  if self.closed or state == nil or receipt ~= state.handle then
    return nil, "stale"
  end
  if state.acknowledged then
    return { bonusGranted = state.bonusGranted }
  end
  local granted = false
  local candidate
  if state.bonusEligible then
    candidate = copy(self.service._bucket)
    candidate.statistics.premierBallsEarned = math.min(999999, candidate.statistics.premierBallsEarned + 1)
  end
  if state.bonusEligible and self.service._bag:hasSpace("PREMIER_BALL", 1) then
    granted = self.service._bag:add("PREMIER_BALL", 1)
    if granted then
      self.service._bucket = candidate
      self.service._revision = self.service._revision + 1
    end
  end
  state.acknowledged = true
  state.bonusGranted = granted
  return { bonusGranted = granted }
end

function sessionMethods:close()
  if self.closed then
    return
  end
  self.closed, self.quote, self.receipt, self.receiptState = true, nil, nil, nil
  self.projection, self.staticEntries = nil, nil
  if self.service._active == self then
    self.service._active = nil
  end
end

return MartService
