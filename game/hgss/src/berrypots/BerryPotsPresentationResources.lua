-- The lazy field-owned Berry Pots preparation leaf: one finite
-- declared visual selection (both panes, the common clips, the
-- selected species' plant clips, and the list-menu tiles) plus text
-- preparation over borrowed owners, staged through one generic menu
-- lease. At most one active per-open lease exists; preparation
-- advances the shared semantic demand and the scoped image candidate
-- the caller funds, without blocking, and release returns every
-- borrowed image exactly once. A later projection needing a new
-- species or message combo re-prepares the composed selection the
-- same way, keeping the previously committed plant groups warm
-- inside the open. Borrowed fonts, image pool, filesystem, window
-- renderer, item icons, and derived request service are never
-- released here.

local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BerryPotsSurface = require("game.hgss.src.berrypots.BerryPotsSurface")
local BerryPotsTextContract = require("game.hgss.src.berrypots.BerryPotsTextContract")
local MenuLease = require("libs.hgss.src.ui.MenuLease")
local MenuVisualBundle = require("libs.hgss.src.ui.MenuVisualBundle")

---@class BerryPotsPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _frameIndex integer? selected player frame
---@field _itemIcons table<string, unknown> borrowed shared item icon provider
---@field _menuLease MenuLease generic per-open lease owner
---@field _lease table<string, unknown>? the one active per-open wrapper lease
---@field _released boolean
local BerryPotsPresentationResources = {}
BerryPotsPresentationResources.__index = BerryPotsPresentationResources

---@class BerryPotsPresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field text1 table<string, unknown> borrowed Font1 renderer
---@field text4 table<string, unknown> borrowed Font4 renderer
---@field window table<string, unknown> borrowed window renderer
---@field frameIndex integer? selected player frame
---@field itemIcons table<string, unknown> borrowed shared item icon provider

---@param value unknown
---@return boolean
local function isIntegerValue(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

-- The producer projection contract (BerryPotsScreenState:_projection):
-- a dense pot sequence; every entry names its berry and mulch keys
-- (string, or false when absent) with display names for present keys
-- and an integer yield for planted pots. Holes, truncated arrays,
-- and missing names are admission errors, never silently omitted
-- species.
---@param projection unknown
local function validateProjection(projection)
  assert(type(projection) == "table", "planter preparation requires its projection")
  local record = projection --[[@as table<string, unknown>]]
  local pots = record.pots
  assert(type(pots) == "table", "planter projections carry their pots")
  local potList = pots --[[@as table<unknown, unknown>]]
  local count = 0
  for key in pairs(potList) do
    count = count + 1
    assert(
      isIntegerValue(key) and key --[[@as integer]] >= 1 and key --[[@as integer]] <= #potList,
      "planter projection pots are dense"
    )
  end
  assert(count == #potList, "planter projection pots are dense")
  assert(#potList >= 4, "planter projections carry every pot")
  for index = 1, #potList do
    local entry = potList[index]
    assert(type(entry) == "table", "planter projection entries are records")
    local pot = entry --[[@as table<string, unknown>]]
    local berryKey = pot.berryKey
    assert(type(berryKey) == "string" or berryKey == false, "planter projections name their berry keys")
    if type(berryKey) == "string" then
      assert(type(pot.berryName) == "string", "planter projections name their berries")
      assert(isIntegerValue(pot.yield) and pot.yield --[[@as integer]] >= 0, "planter projections carry their yields")
    end
    local mulchKey = pot.mulchKey
    assert(type(mulchKey) == "string" or mulchKey == false, "planter projections name their mulch keys")
    if type(mulchKey) == "string" then
      assert(type(pot.mulchName) == "string", "planter projections name their mulches")
    end
  end
end

---@param opts BerryPotsPresentationResources.Options
---@return BerryPotsPresentationResources
function BerryPotsPresentationResources.new(opts)
  assert(type(opts) == "table", "planter preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "planter preparation borrows the version cache")
  assert(
    type(opts.graphics) == "table" and type(opts.graphics.newQuad) == "function",
    "planter preparation borrows its graphics host"
  )
  assert(type(opts.imagePool) == "table", "planter preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "planter preparation borrows the semantic cache host")
  assert(type(opts.text1) == "table", "planter preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "planter preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "planter preparation borrows the window renderer")
  assert(type(opts.itemIcons) == "table", "planter preparation borrows the shared item icon provider")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _frameIndex = opts.frameIndex,
    _itemIcons = opts.itemIcons,
    _menuLease = MenuLease.new({ pool = opts.imagePool, graphics = opts.graphics }),
    _lease = nil,
    _released = false,
  }, BerryPotsPresentationResources)
end

-- The fixed base declarations, compiled once from the manifest:
-- both panes, every common clip, and the dense list-tile array.
---@param manifest table<string, unknown>
---@return table<string, unknown> base declaration groups
local function buildBase(manifest)
  local backgrounds = assert(manifest.backgrounds, "the manifest publishes its backgrounds")
  local base = {
    backgrounds = {
      top = MenuVisualBundle.imageDeclaration(backgrounds.top, "background top"),
      bottom = MenuVisualBundle.imageDeclaration(backgrounds.bottom, "background bottom"),
    },
    common = {},
    listMenu = {},
  }
  local common = assert(manifest.common, "the manifest publishes its common clips")
  for _, role in ipairs(BerryPotsCache.COMMON_CLIP_ROLES) do
    base.common[role] = MenuVisualBundle.clipDeclaration(common[role], "common clip " .. role, { elapsedScale = 2 })
  end
  local listMenu = assert(manifest.listMenu, "the manifest publishes its list menu")
  local tiles = assert(listMenu.tiles, "the list menu publishes its tiles")
  assert(type(tiles) == "table" and #tiles >= 1, "the list menu publishes its tiles")
  local declarations = {}
  for index, tile in ipairs(tiles) do
    declarations[index] = MenuVisualBundle.imageDeclaration(tile, "list tile " .. index)
  end
  base.listMenu.tiles = declarations
  return base
end

---@class BerryPotsLeaseState
---@field base table<string, unknown>?
---@field plantDecls table<string, table<string, unknown>>
---@field lastPlants table<string, unknown>?
---@field staticSpecs PreparedMenuText.Spec[]?
---@field comboSpecs table<string, PreparedMenuText.Spec>

-- One species' three stage declarations, compiled lazily on first
-- selection and reused for the rest of the open.
---@param state BerryPotsLeaseState
---@param manifest table<string, unknown>
---@param berryKey string
---@return table<string, unknown> plant declaration group
local function plantDeclaration(state, manifest, berryKey)
  local cached = state.plantDecls[berryKey]
  if cached ~= nil then
    return cached
  end
  local plants = assert(manifest.plants, "the manifest publishes its plant clips")
  local entry = assert(plants[berryKey], "missing plant group for berry " .. tostring(berryKey))
  assert(type(entry) == "table", "plant group for berry " .. tostring(berryKey) .. " publishes")
  local group = {}
  for _, stage in ipairs(BerryPotsCache.PLANT_STAGE_ROLES) do
    group[stage] = MenuVisualBundle.clipDeclaration(
      entry[stage],
      "plant clip " .. tostring(berryKey) .. " stage " .. stage,
      { elapsedScale = 2 }
    )
  end
  state.plantDecls[berryKey] = group
  return group
end

-- The declarative line specs for one projection. Spec records
-- are immutable declarations compiled once per open: the static
-- plain/row/close set builds on first use, and each combo spec
-- builds once per combo key and is reused thereafter, so a warm
-- preparation re-supplies the identical tables and the text
-- owner skips snapshot comparison for them. The lease prepares
-- these specs synchronously through its own text owner.
---@param owner BerryPotsPresentationResources
---@param state BerryPotsLeaseState
---@param manifest table<string, unknown>
---@param projection table<string, unknown>
---@return PreparedMenuText.Spec[] dense declarative line specs
local function textSpecsFor(owner, state, manifest, projection)
  local messages = assert(manifest.messages, "the manifest publishes its messages")
  ---@param role string
  ---@param label string
  ---@return MessageToken[]
  local function messageFor(role, label)
    return assert(messages[role], label .. " publishes: " .. role)
  end
  if state.staticSpecs == nil then
    local statics = {}
    -- Plain status roles print through the wide window with no
    -- slots, except idle: retail prints TOUCH_POT through the
    -- narrow 152px window and every other message through the
    -- wide 216px one.
    for _, role in ipairs(BerryPotsTextContract.PLAIN_STATUS_ROLES) do
      statics[#statics + 1] = {
        bucket = BerryPotsTextContract.STATUS_BUCKET,
        key = role,
        role = "status message " .. role,
        font = owner._text1,
        width = role == "idle" and 152 or 216,
        tokens = messageFor(role, "status message"),
      }
    end
    -- Context row labels print centered in Font4 over their 112px
    -- rows; the close label centers in its 48px window the same way.
    for _, role in ipairs(BerryPotsTextContract.ROW_ROLES) do
      statics[#statics + 1] = {
        bucket = BerryPotsTextContract.ROW_BUCKET,
        key = role,
        role = "row label " .. role,
        font = owner._text4,
        width = 112,
        align = "center",
        tokens = messageFor(role, "row label"),
      }
    end
    local closeRole = BerryPotsTextContract.CLOSE_ROLE
    statics[#statics + 1] = {
      bucket = BerryPotsTextContract.ROW_BUCKET,
      key = closeRole,
      role = "close label",
      font = owner._text4,
      width = 48,
      align = "center",
      tokens = messageFor(closeRole, "close label"),
    }
    state.staticSpecs = statics
  end
  ---@type PreparedMenuText.Spec[]
  local specs = {}
  for _, spec in
    ipairs(state.staticSpecs --[[@as PreparedMenuText.Spec[] ]])
  do
    specs[#specs + 1] = spec
  end
  local function comboSpec(key, build)
    local cached = state.comboSpecs[key]
    if cached == nil then
      cached = build()
      state.comboSpecs[key] = cached
    end
    specs[#specs + 1] = cached
  end
  -- Substitution combos for every pot the projection names. Keys
  -- come only from the shared text contract, so the standing
  -- message key the screen computes matches these specs exactly.
  for _, entry in ipairs(projection.pots) do
    if entry.berryKey ~= false and entry.berryKey ~= nil then
      local berryName = assert(entry.berryName, "projections name their berries")
      local berryKey = assert(entry.berryKey, "projections name their berry keys")
      for _, role in ipairs(BerryPotsTextContract.BERRY_NAME_ROLES) do
        local key = assert(BerryPotsTextContract.comboKeyFor(role, entry))
        comboSpec(key, function()
          return {
            bucket = BerryPotsTextContract.COMBO_BUCKET,
            key = key,
            role = "combo " .. role .. " for berry " .. tostring(berryKey),
            font = owner._text1,
            width = 216,
            template = messageFor(role, "combo message"),
            values = { [0] = berryName },
          }
        end)
      end
      local quantity = assert(entry.yield, "projections carry their yields")
      for _, role in ipairs(BerryPotsTextContract.BERRY_YIELD_ROLES) do
        local key = assert(BerryPotsTextContract.comboKeyFor(role, entry))
        comboSpec(key, function()
          return {
            bucket = BerryPotsTextContract.COMBO_BUCKET,
            key = key,
            role = "combo " .. role .. " for berry " .. tostring(berryKey) .. " yield " .. tostring(quantity),
            font = owner._text1,
            width = 216,
            template = messageFor(role, "combo message"),
            values = { [0] = berryName, [1] = quantity },
          }
        end)
      end
    end
    if entry.mulchKey ~= false and entry.mulchKey ~= nil then
      local mulchName = assert(entry.mulchName, "projections name their mulches")
      local mulchKey = assert(entry.mulchKey, "projections name their mulch keys")
      for _, role in ipairs(BerryPotsTextContract.MULCH_ROLES) do
        local key = assert(BerryPotsTextContract.comboKeyFor(role, entry))
        comboSpec(key, function()
          return {
            bucket = BerryPotsTextContract.COMBO_BUCKET,
            key = key,
            role = "combo " .. role .. " for mulch " .. tostring(mulchKey),
            font = owner._text1,
            width = 216,
            template = messageFor(role, "combo message"),
            values = { [2] = mulchName },
          }
        end)
      end
    end
  end
  return specs
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the pots art through one bundle scope,
-- builds the stable renderer over those borrows, and commits one
-- whole asset bundle.
---@param _ table<string, unknown> detached snapshot the lease will draw
---@return table<string, unknown> lease with prepare/discard/release
function BerryPotsPresentationResources:acquire(_)
  assert(not self._released, "planter preparation is released")
  assert(self._lease == nil, "one planter lease owns the presented lifetime")
  assert(type(_) == "table", "planter leases snapshot their projection")
  local owner = self
  ---@type BerryPotsLeaseState
  local state = { base = nil, plantDecls = {}, lastPlants = nil, staticSpecs = nil, comboSpecs = {} }
  local function demandHook(_)
    local request =
      assert(owner._derivedAssets.requestBerryPots, "planter preparation requests through the semantic cache host") --[[@as fun(urgency: string): (boolean?, string?)]]
    local ready, failure = request("required")
    if failure ~= nil then
      return false, tostring(failure)
    end
    return ready == true
  end
  local function loadManifestHook()
    local ok, manifest = pcall(BerryPotsCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      error("berry pots manifest is unavailable: " .. tostring(manifest), 0)
    end
    return manifest --[[@as table<string, unknown>]]
  end
  local function buildRendererHook(ctx)
    local manifest = assert(ctx.manifest, "berry pots renderer failed: the manifest publishes its text colors")
    local ok, renderer = pcall(BerryPotsSurface.newRenderer, {
      textColors = manifest.textColors,
      text1 = owner._text1,
      text4 = owner._text4,
      window = owner._window,
      frameIndex = owner._frameIndex,
      itemIcons = owner._itemIcons,
    })
    if not ok then
      error("berry pots renderer failed: " .. tostring(renderer), 0)
    end
    return renderer --[[@as table<string, unknown>]]
  end
  local function selectionHook(manifest, projection, committedAssets)
    local manifestRecord = assert(manifest, "prepared leases resolve their manifest before commit")
    --[[@as table<string, unknown>]]
    local projectionRecord = projection --[[@as table<string, unknown>]]
    if state.base == nil then
      state.base = buildBase(manifestRecord)
    end
    local base = state.base --[[@as table<string, unknown>]]
    -- The selection: stable base groups overlaid with the warm
    -- committed plant subtree and this projection's species. The
    -- committed map itself is reused until a new species needs
    -- adding, so a steady projection rebuilds no species map.
    local plants = {}
    if committedAssets ~= nil then
      local committedPlants = committedAssets.plants
      if type(committedPlants) == "table" then
        plants = committedPlants --[[@as table<string, unknown>]]
      end
    end
    local needsPlantCopy = false
    for _, entry in ipairs(projectionRecord.pots) do
      if type(entry.berryKey) == "string" and plants[entry.berryKey] == nil then
        needsPlantCopy = true
        break
      end
    end
    if needsPlantCopy then
      local copiedPlants = {}
      for berryKey, group in pairs(plants) do
        copiedPlants[berryKey] = group
      end
      plants = copiedPlants
    end
    for _, entry in ipairs(projectionRecord.pots) do
      assert(type(entry) == "table", "planter projection entries are records")
      if entry.berryKey ~= false and entry.berryKey ~= nil then
        assert(type(entry.berryKey) == "string", "planter projections name their berry keys")
        plants[entry.berryKey] = plantDeclaration(state, manifestRecord, entry.berryKey)
      end
    end
    state.lastPlants = plants
    -- Draw-time resources warm at preparation, never during paint:
    -- the status frame's tile quads and this projection's berry
    -- flight icons (one per distinct planted species) materialize
    -- through their shared owners before anything publishes.
    if owner._frameIndex ~= nil then
      owner._window:prepareFrames({ owner._frameIndex })
    end
    local iconKeys, seenIconKeys = {}, {}
    for _, entry in ipairs(projectionRecord.pots) do
      if type(entry.berryKey) == "string" and seenIconKeys[entry.berryKey] ~= true then
        seenIconKeys[entry.berryKey] = true
        iconKeys[#iconKeys + 1] = entry.berryKey
      end
    end
    if #iconKeys > 0 then
      owner._itemIcons:prepareIcons(iconKeys)
    end
    return {
      backgrounds = base.backgrounds,
      common = base.common,
      listMenu = base.listMenu,
      plants = plants,
    }
  end
  local function textSpecsHook(manifest, projection)
    local manifestRecord = manifest --[[@as table<string, unknown>]]
    local projectionRecord = projection --[[@as table<string, unknown>]]
    return textSpecsFor(owner, state, manifestRecord, projectionRecord)
  end
  local function buildAssetsHook(ctx)
    local manifestRecord = assert(ctx.manifest, "prepared leases resolve their manifest before commit")
    --[[@as table<string, unknown>]]
    local growth = assert(manifestRecord.growth, "the manifest publishes its growth facts")
    assert(type(growth) == "table", "the manifest publishes its growth facts")
    return {
      growth = growth,
      renderer = ctx.renderer,
      plants = state.lastPlants,
    }
  end
  ---@type MenuLeaseHooks
  local hooks = {
    demand = demandHook,
    loadManifest = loadManifestHook,
    buildRenderer = buildRendererHook,
    selection = selectionHook,
    textSpecs = textSpecsHook,
    buildAssets = buildAssetsHook,
  }
  local inner = self._menuLease:acquire(hooks)
  local lease = { _released = false }
  ---@param nextProjection table<string, unknown>
  ---@param allowance { remaining: integer }
  ---@return table<string, unknown>
  function lease:prepare(nextProjection, allowance)
    if self._released or owner._released then
      return { kind = "failed", error = "planter lease is released" }
    end
    assert(
      type(allowance) == "table"
        and type(allowance.remaining) == "number"
        and allowance.remaining >= 0
        and allowance.remaining % 1 == 0,
      "planter preparation requires the caller's shared allowance"
    )
    validateProjection(nextProjection)
    return inner:prepare(nextProjection, allowance)
  end
  --- Drops only the staged candidate, keeping the committed
  -- generation and the stable renderer.
  ---@return string? first cleanup failure
  function lease:discard()
    if self._released then
      return nil
    end
    return inner:discard()
  end
  --- Releases the per-open lease, returning every acquired image
  -- lease exactly once after the owned renderer releases.
  ---@return string? first cleanup failure
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    local failure = inner:release()
    if owner._lease == self then
      owner._lease = nil
    end
    return failure
  end
  self._lease = lease
  return lease
end

-- Idempotent release of the field lifetime: invalidates the active
-- lease and returns every acquired image lease exactly once,
-- releasing only the owned renderer. Borrowed fonts, image pool,
-- filesystem, window renderer, item icons, and derived request
-- service stay alive.
---@return string? first cleanup failure
function BerryPotsPresentationResources:release()
  if self._released then
    return nil
  end
  self._released = true
  return self._menuLease:release()
end

return BerryPotsPresentationResources
