-- The lazy field-owned Berry Pots preparation leaf: one finite image
-- demand set (both panes, the common clips, the visible species'
-- plant clips, and the list-menu tiles) plus text/window preparation
-- over borrowed owners. At most one active per-open lease exists;
-- preparation advances the shared semantic demand and one scoped
-- pooled image candidate without blocking, and release returns every
-- borrowed image exactly once. A later projection needing a new
-- species or message combo re-prepares the union set the same way.
-- Borrowed fonts, image pool, filesystem, window renderer, item
-- icons, and derived request service are never released here.

local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BerryPotsSurface = require("game.hgss.src.berrypots.BerryPotsSurface")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local WindowTextLayout = require("libs.hgss.src.ui.WindowTextLayout")

---@class BerryPotsPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _frameIndex integer? selected player frame
---@field _itemIcons table<string, unknown> borrowed shared item icon provider
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local BerryPotsPresentationResources = {}
BerryPotsPresentationResources.__index = BerryPotsPresentationResources

---@class BerryPotsPresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics? host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field text1 table<string, unknown> borrowed Font1 renderer
---@field text4 table<string, unknown> borrowed Font4 renderer
---@field window table<string, unknown> borrowed window renderer
---@field frameIndex integer? selected player frame
---@field itemIcons table<string, unknown> borrowed shared item icon provider

---@param opts BerryPotsPresentationResources.Options
---@return BerryPotsPresentationResources
function BerryPotsPresentationResources.new(opts)
  assert(type(opts) == "table", "planter preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "planter preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "planter preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "planter preparation borrows the semantic cache host")
  assert(type(opts.text1) == "table", "planter preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "planter preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "planter preparation borrows the window renderer")
  assert(type(opts.itemIcons) == "table", "planter preparation borrows the shared item icon provider")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _frameIndex = opts.frameIndex,
    _itemIcons = opts.itemIcons,
    _lease = nil,
    _released = false,
  }, BerryPotsPresentationResources)
end

---@param lease table<string, unknown>
---@return string? first cleanup failure
local function releaseLeaseInterests(lease)
  local firstFailure = nil
  local renderer = lease._renderer
  lease._renderer = nil
  if renderer ~= nil then
    local ok, failure = pcall(renderer.release, renderer)
    if not ok then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  local scope = lease._scope
  lease._scope = nil
  if scope ~= nil then
    local ok, failure = pcall(scope.release, scope)
    if not ok and firstFailure == nil then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  lease._manifest = nil
  lease._committed = nil
  return firstFailure
end

---@param lease table<string, unknown>
---@return string? first cleanup failure
local function discardLeaseInterests(lease)
  local firstFailure = nil
  local renderer = lease._renderer
  lease._renderer = nil
  if renderer ~= nil then
    local ok, failure = pcall(renderer.release, renderer)
    if not ok then
      firstFailure = tostring(failure)
    end
  end
  local scope = lease._scope
  if scope ~= nil then
    local ok, failure = pcall(scope.discard, scope)
    if not ok then
      firstFailure = firstFailure or tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  return firstFailure
end

---@param lease table<string, unknown>
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failCleanup(lease, primary)
  local cleanup = discardLeaseInterests(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; release: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

-- The image paths one projection needs, unioned with every species
-- the lease has already committed to (a re-preparation only grows
-- the set, so the candidate shares the earlier borrows).
---@param lease table<string, unknown>
---@param manifest table<string, unknown>
---@param projection table<string, unknown>
---@return string[] paths, table<string, boolean> species
local function neededPaths(lease, manifest, projection)
  local species = {}
  for key in pairs(lease._species) do
    species[key] = true
  end
  for _, entry in ipairs(assert(projection.pots, "planter projections carry their pots")) do
    if entry.berryKey ~= false and entry.berryKey ~= nil then
      species[entry.berryKey] = true
    end
  end
  local paths = {}
  local function add(record)
    paths[#paths + 1] = assert(record.image, "planter visuals carry their image")
  end
  add(assert(manifest.backgrounds.top, "top pane publishes"))
  add(assert(manifest.backgrounds.bottom, "bottom pane publishes"))
  for _, clip in pairs(assert(manifest.common, "common clips publish")) do
    for _, frame in ipairs(assert(clip.frames, "common clips carry frames")) do
      add(frame)
    end
  end
  local plants = assert(manifest.plants, "plant clips publish")
  for berryKey in pairs(species) do
    local entry = assert(plants[berryKey], "planter species publish: " .. tostring(berryKey))
    for _, stage in ipairs({ "growing", "bloom", "ripe" }) do
      for _, frame in ipairs(assert(entry[stage].frames, "plant clips carry frames")) do
        add(frame)
      end
    end
  end
  for _, tile in ipairs(assert(manifest.listMenu.tiles, "list tiles publish")) do
    add(tile)
  end
  return paths, species
end

-- Lays out every message line one projection needs (plus the plain
-- roles and row labels) into the lease's accumulating text set.
---@param owner BerryPotsPresentationResources
---@param lease table<string, unknown>
---@param manifest table<string, unknown>
---@param projection table<string, unknown>
local function prepareTexts(owner, lease, manifest, projection)
  local messages = assert(manifest.messages, "the manifest publishes its messages")
  local fontDef1 = assert(owner._text1.fontDef, "status text borrows the Font1 definition")
  local fontDef4 = assert(owner._text4.fontDef, "label text borrows the Font4 definition")
  local texts = lease._texts
  local function layout(tokens, fontDef, width, x, y)
    return WindowTextLayout.layout(tokens, fontDef, { width = width, x = x, y = y })
  end
  local function addLines(bucket, key, lines, font)
    if bucket[key] ~= nil then
      return
    end
    bucket[key] = lines
    for _, line in ipairs(lines) do
      font:prepareLineQuads(line.tokens)
    end
  end
  -- Plain status roles print through the wide window with no slots,
  -- except idle: retail prints TOUCH_POT through the narrow 152px
  -- window and every other message through the wide 216px one.
  for _, role in ipairs({ "idle", "noBerries", "noFertilizer", "wateringHelp", "watered", "softSoil" }) do
    local width = role == "idle" and 152 or 216
    addLines(
      texts.roles,
      role,
      layout(assert(messages[role], "message publishes: " .. role), fontDef1, width, 0, 0),
      owner._text1
    )
  end
  -- Context row labels print centered in Font4 over their 112px rows.
  for _, role in ipairs({ "exit", "water", "plant", "fertilize", "take" }) do
    local tokens = assert(messages[role], "row label publishes: " .. role)
    local width = owner._text4:lineWidth(tokens)
    addLines(texts.rows, role, layout(tokens, fontDef4, 112, math.floor((112 - width) / 2), 0), owner._text4)
  end
  local closeTokens = assert(messages.close, "the close label publishes")
  local closeWidth = owner._text4:lineWidth(closeTokens)
  addLines(texts, "closeLabel", layout(closeTokens, fontDef4, 48, math.floor((48 - closeWidth) / 2), 0), owner._text4)
  -- Substitution combos for every pot the projection names.
  for _, entry in ipairs(projection.pots) do
    if entry.berryKey ~= false and entry.berryKey ~= nil then
      local berryName = assert(entry.berryName, "projections name their berries")
      local berryNameSlots = { [0] = berryName }
      local berryRoles = {
        planted = berryNameSlots,
        sprouted = berryNameSlots,
        growing = berryNameSlots,
        bloom = berryNameSlots,
        berryPlanted = berryNameSlots,
        putAway = berryNameSlots,
        bagFull = berryNameSlots,
      }
      for role, values in pairs(berryRoles) do
        local tokens =
          BerryPotsSurface.formatTemplate(assert(messages[role], "message publishes: " .. role), values, fontDef1)
        addLines(texts.combos, role .. "|" .. entry.berryKey, layout(tokens, fontDef1, 216, 0, 0), owner._text1)
      end
      local quantity = tostring(assert(entry.yield, "projections carry their yields"))
      for _, role in ipairs({ "hasBerries", "picked" }) do
        local tokens = BerryPotsSurface.formatTemplate(
          assert(messages[role], "message publishes: " .. role),
          { [0] = berryName, [1] = quantity },
          fontDef1
        )
        addLines(
          texts.combos,
          role .. "|" .. entry.berryKey .. "|" .. entry.yield,
          layout(tokens, fontDef1, 216, 0, 0),
          owner._text1
        )
      end
    end
    if entry.mulchKey ~= false and entry.mulchKey ~= nil then
      local mulchName = assert(entry.mulchName, "projections name their mulches")
      for _, role in ipairs({ "mulchLaid", "mulchScattered" }) do
        local tokens = BerryPotsSurface.formatTemplate(
          assert(messages[role], "message publishes: " .. role),
          { [2] = mulchName },
          fontDef1
        )
        addLines(texts.combos, role .. "|" .. entry.mulchKey, layout(tokens, fontDef1, 216, 0, 0), owner._text1)
      end
    end
  end
end

---@param owner BerryPotsPresentationResources
---@param lease table<string, unknown>
---@param projection table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease, projection)
  local derived = owner._derivedAssets
  local request = assert(derived.requestBerryPots, "planter preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(BerryPotsCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(lease, "berry pots manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths, species = neededPaths(lease, manifest, projection)
  local scope = assert(lease._scope, "a live planter lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  local prepared = {}
  -- Prepared records carry no origin of their own: the surface adds
  -- the sampled frame's signed origin to the retail sprite anchor,
  -- and PreparedMenuVisual applies this record's (zero) offset
  -- there, so the origin lands exactly once.
  local function prepareRecord(record)
    if prepared[record.image] ~= nil then
      return
    end
    local visual = MenuVisual.visual({
      image = record.image,
      width = assert(record.width, "planter visuals carry their width"),
      height = assert(record.height, "planter visuals carry their height"),
      offsetX = 0,
      offsetY = 0,
    })
    prepared[record.image] = PreparedMenuVisual.prepare(rawImages, visual)
  end
  prepareRecord(assert(manifest.backgrounds.top, "top pane publishes"))
  prepareRecord(assert(manifest.backgrounds.bottom, "bottom pane publishes"))
  for _, clip in pairs(assert(manifest.common, "common clips publish")) do
    for _, frame in ipairs(assert(clip.frames, "common clips carry frames")) do
      prepareRecord(frame)
    end
  end
  for berryKey in pairs(species) do
    local entry = assert(manifest.plants[berryKey], "planter species publish: " .. tostring(berryKey))
    for _, stage in ipairs({ "growing", "bloom", "ripe" }) do
      for _, frame in ipairs(assert(entry[stage].frames, "plant clips carry frames")) do
        prepareRecord(frame)
      end
    end
  end
  for _, tile in ipairs(assert(manifest.listMenu.tiles, "list tiles publish")) do
    prepareRecord(tile)
  end

  prepareTexts(owner, lease, manifest, projection)
  lease._species = species

  local function prepareClip(clip)
    local frames = {}
    for _, frame in ipairs(assert(clip.frames, "planter clips carry their frames")) do
      frames[#frames + 1] = {
        visual = MenuVisual.visual({
          image = frame.image,
          width = frame.width,
          height = frame.height,
          offsetX = frame.offsetX,
          offsetY = frame.offsetY,
        }),
        durationTicks = frame.ticks,
      }
    end
    return MenuVisual.prepareClip({
      frames = frames,
      direction = "forward",
      playback = clip.playback == "loop" and "loop" or "once",
      loopFrom = clip.loopFrom,
    })
  end
  local preparedClips = {}
  for role, clip in pairs(assert(manifest.common, "common clips publish")) do
    preparedClips[role] = prepareClip(clip)
  end
  local preparedPlants = {}
  for berryKey in pairs(species) do
    local entry = assert(manifest.plants[berryKey], "planter species publish: " .. tostring(berryKey))
    preparedPlants[berryKey] = {
      growing = prepareClip(entry.growing),
      bloom = prepareClip(entry.bloom),
      ripe = prepareClip(entry.ripe),
    }
  end

  local okRenderer, renderer = pcall(BerryPotsSurface.newRenderer, {
    manifest = manifest,
    prepared = prepared,
    texts = lease._texts,
    clips = preparedClips,
    plants = preparedPlants,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    frameIndex = owner._frameIndex,
    itemIcons = owner._itemIcons,
  })
  if not okRenderer then
    return failCleanup(lease, "berry pots renderer failed: " .. tostring(renderer))
  end
  local previousRenderer = lease._renderer
  lease._renderer = renderer
  local committed = {
    manifest = manifest,
    growth = manifest.growth,
    images = rawImages,
    prepared = prepared,
    renderer = renderer,
    text1 = owner._text1,
    text4 = owner._text4,
  }
  lease._committed = committed
  local adopted = false
  ---@return string? first retirement cleanup failure
  local function adopt()
    if adopted then
      return nil
    end
    adopted = true
    local retire = scope:adopt(candidate)
    local retireFailure = retire()
    if previousRenderer ~= nil then
      local okRelease, releaseFailure = pcall(previousRenderer.release, previousRenderer)
      if not okRelease and retireFailure == nil then
        retireFailure = tostring(releaseFailure)
      elseif releaseFailure ~= nil and retireFailure == nil then
        retireFailure = tostring(releaseFailure)
      end
    end
    return retireFailure
  end
  lease._adopt = adopt
  return { kind = "ready", assets = committed, adopt = adopt }
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the pots art through one scope, builds the
-- renderer over those borrows, and commits one whole asset bundle.
---@param projection table<string, unknown> detached snapshot the lease will draw
---@return table<string, unknown> lease with prepare/release
function BerryPotsPresentationResources:acquire(projection)
  assert(not self._released, "planter preparation is released")
  assert(self._lease == nil, "one planter lease owns the presented lifetime")
  assert(type(projection) == "table", "planter leases snapshot their projection")
  local owner = self
  local lease = {
    _owner = owner,
    _projection = projection,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _renderer = nil,
    _committed = nil,
    _species = {},
    _texts = { roles = {}, rows = {}, combos = {} },
  }
  function lease:prepare(nextProjection)
    if self._released then
      return { kind = "failed", error = "planter lease is released" }
    end
    local effective = nextProjection or self._projection
    assert(type(effective) == "table", "planter preparation resolves its projection")
    local ok, outcome = pcall(prepareLease, owner, self, effective)
    if not ok then
      local cleanup = releaseLeaseInterests(self)
      if cleanup ~= nil then
        return { kind = "failed", error = tostring(outcome) .. "; release: " .. tostring(cleanup) }
      end
      return { kind = "failed", error = tostring(outcome) }
    end
    return outcome
  end
  --- Releases the per-open lease, returning every acquired image
  -- lease exactly once after the owned renderer releases.
  ---@return string? first cleanup failure
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    local failure = nil
    if not owner._released then
      failure = releaseLeaseInterests(self)
    end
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
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    lease._released = true
    return releaseLeaseInterests(lease)
  end
  return nil
end

return BerryPotsPresentationResources
