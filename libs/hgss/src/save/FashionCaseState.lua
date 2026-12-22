-- Owns the persisted HGSS Fashion Case inventory: accessory quantities and
-- contest-background receipt order.

---@class FashionCaseState
---@field private counts integer[]
---@field private wallpapers integer[]
local FashionCaseState = {}
FashionCaseState.__index = FashionCaseState

FashionCaseState.SCHEMA = "hgss-fashion-case-v2"
FashionCaseState.LEGACY_SCHEMA = "hgss-fashion-case-v1"

local ACCESSORY_COUNT = 100
local STACKABLE_ACCESSORY_COUNT = 61
local STACKABLE_ACCESSORY_MAX = 9
local WALLPAPER_COUNT = 18
local WALLPAPER_NOT_OWNED = WALLPAPER_COUNT
local GIFT_WALLPAPER_COUNT = 14
local GIVABLE_ACCESSORY_FIRST = 34
local GIVABLE_ACCESSORY_LAST = 49
local NO_GIVABLE_ACCESSORY = 0xFFFF
local GIFT_ACCESSORY_IDS = {
  47,
  56,
  57,
  58,
  59,
  60,
  61,
  62,
  63,
  64,
  65,
  66,
  67,
  68,
  69,
  70,
  71,
  72,
  73,
  74,
  75,
  76,
  77,
  78,
  79,
  80,
  81,
  82,
  83,
  84,
  85,
  86,
  87,
  88,
  89,
  90,
  91,
  95,
  96,
}

---@param rng { nextInt: fun(self: table<string, unknown>, maxExclusive: integer): integer } script RNG
---@param maxExclusive integer
---@return integer
local function draw(rng, maxExclusive)
  assert(type(rng) == "table" and type(rng.nextInt) == "function", "Fashion Case draw requires the script RNG")
  return rng:nextInt(maxExclusive)
end

---@param accessoryId integer
local function checkAccessoryId(accessoryId)
  assert(
    type(accessoryId) == "number" and accessoryId % 1 == 0 and accessoryId >= 0 and accessoryId < ACCESSORY_COUNT,
    "Fashion Case accessory id must be an integer in 0..99"
  )
end

---@param accessoryId integer
---@return integer
local function accessoryCap(accessoryId)
  return accessoryId < STACKABLE_ACCESSORY_COUNT and STACKABLE_ACCESSORY_MAX or 1
end

---@param quantity unknown
local function checkQuantity(quantity)
  assert(
    type(quantity) == "number" and quantity % 1 == 0 and quantity >= 0,
    "Fashion Case quantity must be a nonnegative integer"
  )
end

---@param backgroundId integer
local function checkBackgroundId(backgroundId)
  assert(
    type(backgroundId) == "number" and backgroundId % 1 == 0 and backgroundId >= 0 and backgroundId < WALLPAPER_COUNT,
    "Fashion Case contest background id must be an integer in 0..17"
  )
end

---@return integer[]
local function emptyWallpapers()
  local wallpapers = {}
  for index = 1, WALLPAPER_COUNT do
    wallpapers[index] = WALLPAPER_NOT_OWNED
  end
  return wallpapers
end

---@param record table<string, unknown>
---@return integer[]
local function validateCounts(record)
  assert(type(record.counts) == "table", "Fashion Case counts must be an array")
  local countFields = 0
  for key in pairs(record.counts) do
    assert(
      type(key) == "number" and key % 1 == 0 and key >= 1 and key <= ACCESSORY_COUNT,
      "Fashion Case counts must have exactly 100 entries"
    )
    countFields = countFields + 1
  end
  assert(countFields == ACCESSORY_COUNT, "Fashion Case counts must have exactly 100 entries")

  local counts = {}
  for index = 1, ACCESSORY_COUNT do
    local quantity = record.counts[index]
    local accessoryId = index - 1
    assert(
      type(quantity) == "number" and quantity % 1 == 0 and quantity >= 0 and quantity <= accessoryCap(accessoryId),
      "Fashion Case quantity is outside its accessory cap"
    )
    counts[index] = quantity
  end
  return counts
end

---@param record table<string, unknown>
---@return integer[]
local function validateWallpapers(record)
  assert(type(record.wallpapers) == "table", "Fashion Case wallpapers must be an array")
  local wallpaperFields = 0
  for key in pairs(record.wallpapers) do
    assert(
      type(key) == "number" and key % 1 == 0 and key >= 1 and key <= WALLPAPER_COUNT,
      "Fashion Case wallpapers must have exactly 18 entries"
    )
    wallpaperFields = wallpaperFields + 1
  end
  assert(wallpaperFields == WALLPAPER_COUNT, "Fashion Case wallpapers must have exactly 18 entries")

  local wallpapers = {}
  local seenOrder = {}
  local owned = 0
  for index = 1, WALLPAPER_COUNT do
    local order = record.wallpapers[index]
    assert(
      type(order) == "number" and order % 1 == 0 and order >= 0 and order <= WALLPAPER_NOT_OWNED,
      "Fashion Case wallpaper order is outside its range"
    )
    if order ~= WALLPAPER_NOT_OWNED then
      assert(seenOrder[order] == nil, "Fashion Case wallpaper orders must be distinct")
      seenOrder[order] = true
      owned = owned + 1
    end
    wallpapers[index] = order
  end
  for order = 0, owned - 1 do
    assert(seenOrder[order] == true, "Fashion Case wallpaper orders must be contiguous")
  end
  return wallpapers
end

-- Pure v1 -> v2 migration: the old accessory quantities pass through the
-- legacy strict shape and every contest background starts unowned.
---@param record table<string, unknown>
---@return table<string, unknown>
function FashionCaseState.migrateV1(record)
  assert(
    type(record) == "table" and record.schema == FashionCaseState.LEGACY_SCHEMA,
    "Fashion Case v1 migration requires its legacy schema"
  )
  local fields = 0
  for key in pairs(record) do
    assert(key == "schema" or key == "counts", "v1 Fashion Case record has an unknown field")
    fields = fields + 1
  end
  assert(fields == 2, "v1 Fashion Case record requires exactly schema and counts")
  return {
    schema = FashionCaseState.SCHEMA,
    counts = validateCounts(record),
    wallpapers = emptyWallpapers(),
  }
end

---@param record unknown
---@return table<string, unknown>
function FashionCaseState.validate(record)
  assert(type(record) == "table", "Fashion Case record must be a table")
  if record.schema == FashionCaseState.LEGACY_SCHEMA then
    return FashionCaseState.migrateV1(record)
  end
  local fields = 0
  for key in pairs(record) do
    assert(key == "schema" or key == "counts" or key == "wallpapers", "Fashion Case record has an unknown field")
    fields = fields + 1
  end
  assert(fields == 3, "Fashion Case record requires exactly schema, counts, and wallpapers")
  assert(record.schema == FashionCaseState.SCHEMA, "Fashion Case schema is unsupported")
  return {
    schema = FashionCaseState.SCHEMA,
    counts = validateCounts(record --[[@as table<string, unknown>]]),
    wallpapers = validateWallpapers(record --[[@as table<string, unknown>]]),
  }
end

---@return table<string, unknown>
function FashionCaseState.empty()
  local counts = {}
  for index = 1, ACCESSORY_COUNT do
    counts[index] = 0
  end
  return { schema = FashionCaseState.SCHEMA, counts = counts, wallpapers = emptyWallpapers() }
end

---@param record table<string, unknown> the current owner snapshot routed by persistence
---@return FashionCaseState
function FashionCaseState.new(record)
  assert(type(record) == "table", "Fashion Case restore requires the persisted record")
  if record.schema == FashionCaseState.LEGACY_SCHEMA then
    record = FashionCaseState.migrateV1(record)
  end
  assert(record.schema == FashionCaseState.SCHEMA, "Fashion Case restore requires its record schema")
  local counts = {}
  for index = 1, ACCESSORY_COUNT do
    counts[index] = record.counts[index]
  end
  local wallpapers = {}
  for index = 1, WALLPAPER_COUNT do
    wallpapers[index] = record.wallpapers[index]
  end
  return setmetatable({ counts = counts, wallpapers = wallpapers }, FashionCaseState)
end

---@param accessoryId integer
---@return integer
function FashionCaseState:quantity(accessoryId)
  checkAccessoryId(accessoryId)
  return self.counts[accessoryId + 1]
end

---@param accessoryId integer
---@param quantity integer
---@return boolean
function FashionCaseState:canGiveAccessory(accessoryId, quantity)
  checkAccessoryId(accessoryId)
  checkQuantity(quantity)
  return self.counts[accessoryId + 1] + quantity <= accessoryCap(accessoryId)
end

---@param accessoryId integer
---@param quantity integer
function FashionCaseState:giveAccessory(accessoryId, quantity)
  checkAccessoryId(accessoryId)
  checkQuantity(quantity)
  local index = accessoryId + 1
  local nextQuantity = self.counts[index] + quantity
  local cap = accessoryCap(accessoryId)
  if nextQuantity > cap then
    nextQuantity = cap
  end
  self.counts[index] = nextQuantity
end

---@param accessoryId integer
---@return boolean
function FashionCaseState:tryAdd(accessoryId)
  checkAccessoryId(accessoryId)
  local index = accessoryId + 1
  if self.counts[index] >= accessoryCap(accessoryId) then
    return false
  end
  self.counts[index] = self.counts[index] + 1
  return true
end

---@param accessoryId integer
---@param quantity integer
function FashionCaseState:takeAccessory(accessoryId, quantity)
  checkAccessoryId(accessoryId)
  checkQuantity(quantity)
  local index = accessoryId + 1
  if accessoryId < STACKABLE_ACCESSORY_COUNT then
    local current = self.counts[index]
    self.counts[index] = current > quantity and current - quantity or 0
  else
    self.counts[index] = 0
  end
end

---@param accessoryId integer
---@param quantity integer
---@return boolean
function FashionCaseState:hasAccessoryCount(accessoryId, quantity)
  checkAccessoryId(accessoryId)
  checkQuantity(quantity)
  return quantity <= self.counts[accessoryId + 1]
end

---@param backgroundId integer
---@return integer
function FashionCaseState:wallpaperOrder(backgroundId)
  checkBackgroundId(backgroundId)
  return self.wallpapers[backgroundId + 1]
end

---@param backgroundId integer
---@return boolean
function FashionCaseState:hasWallpaper(backgroundId)
  return self:wallpaperOrder(backgroundId) ~= WALLPAPER_NOT_OWNED
end

---@param backgroundId integer
function FashionCaseState:giveContestBackground(backgroundId)
  checkBackgroundId(backgroundId)
  local index = backgroundId + 1
  if self.wallpapers[index] == WALLPAPER_NOT_OWNED then
    local owned = 0
    for slot = 1, WALLPAPER_COUNT do
      if self.wallpapers[slot] ~= WALLPAPER_NOT_OWNED then
        owned = owned + 1
      end
    end
    self.wallpapers[index] = owned
  end
end

function FashionCaseState:giftAccessoriesFull()
  for _, accessoryId in ipairs(GIFT_ACCESSORY_IDS) do
    if self:canGiveAccessory(accessoryId, 1) then
      return false
    end
  end
  return true
end

---@param rng { nextInt: fun(self: table<string, unknown>, maxExclusive: integer): integer } script RNG
---@return integer
function FashionCaseState:getRandomGiftAccessory(rng)
  return GIFT_ACCESSORY_IDS[draw(rng, #GIFT_ACCESSORY_IDS) + 1]
end

function FashionCaseState:hasAllBackdrops()
  for backgroundId = 0, GIFT_WALLPAPER_COUNT - 1 do
    if not self:hasWallpaper(backgroundId) then
      return false
    end
  end
  return true
end

---@param rng { nextInt: fun(self: table<string, unknown>, maxExclusive: integer): integer } script RNG
---@return integer
function FashionCaseState:getRandomMissingBackdrop(rng)
  local missing = {}
  for backgroundId = 0, GIFT_WALLPAPER_COUNT - 1 do
    if not self:hasWallpaper(backgroundId) then
      missing[#missing + 1] = backgroundId
    end
  end
  assert(#missing > 0, "Fashion Case has no missing gift backdrop")
  return missing[draw(rng, #missing) + 1]
end

---@param rng { nextInt: fun(self: table<string, unknown>, maxExclusive: integer): integer } script RNG
---@return integer
function FashionCaseState:getRandomGivableAccessory(rng)
  local candidates = {}
  for accessoryId = GIVABLE_ACCESSORY_FIRST, GIVABLE_ACCESSORY_LAST do
    if self:canGiveAccessory(accessoryId, 1) then
      candidates[#candidates + 1] = accessoryId
    end
  end
  if #candidates == 0 then
    return NO_GIVABLE_ACCESSORY
  end
  return candidates[draw(rng, #candidates) + 1]
end

---@return table<string, unknown>
function FashionCaseState:capture()
  local counts = {}
  for index = 1, ACCESSORY_COUNT do
    counts[index] = self.counts[index]
  end
  local wallpapers = {}
  for index = 1, WALLPAPER_COUNT do
    wallpapers[index] = self.wallpapers[index]
  end
  return { schema = FashionCaseState.SCHEMA, counts = counts, wallpapers = wallpapers }
end

return FashionCaseState
