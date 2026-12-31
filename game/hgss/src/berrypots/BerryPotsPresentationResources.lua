-- The lazy field-owned Berry Pots preparation leaf: one finite
-- declared visual selection (both panes, the common clips, the
-- selected species' plant clips, and the list-menu tiles) plus text
-- preparation over borrowed owners, staged through one bundle scope.
-- At most one active per-open lease exists; preparation advances the
-- shared semantic demand and the scoped image candidate the caller
-- funds, without blocking, and release returns every borrowed image
-- exactly once. A later projection needing a new species or message
-- combo re-prepares the composed selection the same way, keeping the
-- previously committed plant groups warm inside the open. Borrowed
-- fonts, image pool, filesystem, window renderer, item icons, and
-- derived request service are never released here.

local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BerryPotsSurface = require("game.hgss.src.berrypots.BerryPotsSurface")
local MenuVisualBundle = require("libs.hgss.src.ui.MenuVisualBundle")
local WindowTextLayout = require("libs.hgss.src.ui.WindowTextLayout")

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
---@field _lease table<string, unknown>? the one active per-open lease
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

local COMMON_ROLES = {
  "cancel",
  "cancelPressed",
  "soil",
  "seed",
  "sprout",
  "growthEffect",
  "canRest",
  "canPour",
  "cursorTall",
  "cursorShort",
}
local PLANT_STAGES = { "growing", "bloom", "ripe" }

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
  lease._stage = nil
  lease._manifest = nil
  lease._base = nil
  lease._plantDecls = nil
  lease._committedPlants = nil
  return firstFailure
end

-- Drops only the staged candidate: committed visuals, the stable
-- renderer, and the text cache stay exactly as published.
---@param lease table<string, unknown>
---@return string? first cleanup failure
local function discardStage(lease)
  lease._stage = nil
  local scope = lease._scope
  if scope == nil then
    return nil
  end
  local ok, failure = pcall(scope.discard, scope)
  if not ok then
    return tostring(failure)
  end
  if failure ~= nil then
    return tostring(failure)
  end
  return nil
end

---@param lease table<string, unknown>
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failStage(lease, primary)
  local cleanup = discardStage(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; discard: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

---@param record unknown
---@param context string
---@return MenuVisualDeclaration
local function imageDeclaration(record, context)
  assert(type(record) == "table", context .. " publishes its visual")
  local visual = record --[[@as table<string, unknown>]]
  local spec = {
    image = assert(visual.image, context .. " carries its image"),
    width = assert(visual.width, context .. " carries its width"),
    height = assert(visual.height, context .. " carries its height"),
    offsetX = assert(visual.offsetX, context .. " carries its x offset"),
    offsetY = assert(visual.offsetY, context .. " carries its y offset"),
  }
  if visual.region ~= nil then
    spec.region = visual.region
  end
  local ok, declaration = pcall(MenuVisualBundle.image, spec)
  assert(ok, context .. ": " .. tostring(declaration))
  return declaration
end

---@param clip unknown
---@param context string
---@return MenuClipDeclaration
local function clipDeclaration(clip, context)
  assert(type(clip) == "table", context .. " publishes its clip")
  local record = clip --[[@as table<string, unknown>]]
  local playback = record.playback
  local mappedPlayback
  if playback == "loop" then
    mappedPlayback = "loop"
  elseif playback == "once" or playback == "static" then
    mappedPlayback = "once"
  else
    error(context .. " carries unsupported playback: " .. tostring(playback), 0)
  end
  local frames = assert(record.frames, context .. " carries its frames")
  assert(type(frames) == "table" and #frames >= 1, context .. " carries its frames")
  local specFrames = {}
  for index, frame in ipairs(frames) do
    assert(type(frame) == "table", context .. " frame " .. index .. " publishes")
    specFrames[index] = {
      visual = {
        image = assert(frame.image, context .. " frame " .. index .. " carries its image"),
        width = assert(frame.width, context .. " frame " .. index .. " carries its width"),
        height = assert(frame.height, context .. " frame " .. index .. " carries its height"),
        offsetX = assert(frame.offsetX, context .. " frame " .. index .. " carries its x offset"),
        offsetY = assert(frame.offsetY, context .. " frame " .. index .. " carries its y offset"),
      },
      durationTicks = assert(frame.ticks, context .. " frame " .. index .. " carries its ticks"),
    }
    if frame.region ~= nil then
      specFrames[index].visual.region = frame.region
    end
  end
  local ok, declaration = pcall(MenuVisualBundle.clip, {
    frames = specFrames,
    direction = "forward",
    playback = mappedPlayback,
    loopFrom = assert(record.loopFrom, context .. " carries its loop start"),
  })
  assert(ok, context .. ": " .. tostring(declaration))
  return declaration
end

-- The fixed base declarations, compiled once from the manifest:
-- both panes, every common clip, and the dense list-tile array.
---@param manifest table<string, unknown>
---@return table<string, unknown> base declaration groups
local function buildBase(manifest)
  local backgrounds = assert(manifest.backgrounds, "the manifest publishes its backgrounds")
  local base = {
    backgrounds = {
      top = imageDeclaration(backgrounds.top, "background top"),
      bottom = imageDeclaration(backgrounds.bottom, "background bottom"),
    },
    common = {},
    listMenu = {},
  }
  local common = assert(manifest.common, "the manifest publishes its common clips")
  for _, role in ipairs(COMMON_ROLES) do
    base.common[role] = clipDeclaration(common[role], "common clip " .. role)
  end
  local listMenu = assert(manifest.listMenu, "the manifest publishes its list menu")
  local tiles = assert(listMenu.tiles, "the list menu publishes its tiles")
  assert(type(tiles) == "table" and #tiles >= 1, "the list menu publishes its tiles")
  local declarations = {}
  for index, tile in ipairs(tiles) do
    declarations[index] = imageDeclaration(tile, "list tile " .. index)
  end
  base.listMenu.tiles = declarations
  return base
end

-- One species' three stage declarations, compiled lazily on first
-- selection and reused for the rest of the open.
---@param lease table<string, unknown>
---@param manifest table<string, unknown>
---@param berryKey string
---@return table<string, unknown> plant declaration group
local function plantDeclaration(lease, manifest, berryKey)
  local cached = lease._plantDecls[berryKey]
  if cached ~= nil then
    return cached
  end
  local plants = assert(manifest.plants, "the manifest publishes its plant clips")
  local entry = assert(plants[berryKey], "missing plant group for berry " .. tostring(berryKey))
  assert(type(entry) == "table", "plant group for berry " .. tostring(berryKey) .. " publishes")
  local group = {}
  for _, stage in ipairs(PLANT_STAGES) do
    group[stage] = clipDeclaration(entry[stage], "plant clip " .. tostring(berryKey) .. " stage " .. stage)
  end
  lease._plantDecls[berryKey] = group
  return group
end

-- Lays out every message line one projection needs (plus the plain
-- roles and row labels) into the candidate text buckets. Cached
-- lines are reused before any measuring or formatting, and a line
-- key is published only after its quads prepare, so a failure
-- leaves the previously committed text view untouched.
---@param owner BerryPotsPresentationResources
---@param texts table<string, unknown> candidate text buckets
---@param manifest table<string, unknown>
---@param projection table<string, unknown>
local function prepareTexts(owner, texts, manifest, projection)
  local messages = assert(manifest.messages, "the manifest publishes its messages")
  local fontDef1 = assert(owner._text1.fontDef, "status text borrows the Font1 definition")
  local fontDef4 = assert(owner._text4.fontDef, "label text borrows the Font4 definition")
  local function layout(tokens, fontDef, width, x, y)
    return WindowTextLayout.layout(tokens, fontDef, { width = width, x = x, y = y })
  end
  local function addLines(bucket, key, lines, font)
    for _, line in ipairs(lines) do
      font:prepareLineQuads(line.tokens)
    end
    bucket[key] = lines
  end
  -- Plain status roles print through the wide window with no slots,
  -- except idle: retail prints TOUCH_POT through the narrow 152px
  -- window and every other message through the wide 216px one.
  for _, role in ipairs({ "idle", "noBerries", "noFertilizer", "wateringHelp", "watered", "softSoil" }) do
    if texts.roles[role] == nil then
      local width = role == "idle" and 152 or 216
      addLines(
        texts.roles,
        role,
        layout(assert(messages[role], "message publishes: " .. role), fontDef1, width, 0, 0),
        owner._text1
      )
    end
  end
  -- Context row labels print centered in Font4 over their 112px rows.
  for _, role in ipairs({ "exit", "water", "plant", "fertilize", "take" }) do
    if texts.rows[role] == nil then
      local tokens = assert(messages[role], "row label publishes: " .. role)
      local width = owner._text4:lineWidth(tokens)
      addLines(texts.rows, role, layout(tokens, fontDef4, 112, math.floor((112 - width) / 2), 0), owner._text4)
    end
  end
  if texts.closeLabel == nil then
    local closeTokens = assert(messages.close, "the close label publishes")
    local closeWidth = owner._text4:lineWidth(closeTokens)
    addLines(texts, "closeLabel", layout(closeTokens, fontDef4, 48, math.floor((48 - closeWidth) / 2), 0), owner._text4)
  end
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
        local key = role .. "|" .. entry.berryKey
        if texts.combos[key] == nil then
          local tokens =
            BerryPotsSurface.formatTemplate(assert(messages[role], "message publishes: " .. role), values, fontDef1)
          addLines(texts.combos, key, layout(tokens, fontDef1, 216, 0, 0), owner._text1)
        end
      end
      local quantity = tostring(assert(entry.yield, "projections carry their yields"))
      for _, role in ipairs({ "hasBerries", "picked" }) do
        local key = role .. "|" .. entry.berryKey .. "|" .. entry.yield
        if texts.combos[key] == nil then
          local tokens = BerryPotsSurface.formatTemplate(
            assert(messages[role], "message publishes: " .. role),
            { [0] = berryName, [1] = quantity },
            fontDef1
          )
          addLines(texts.combos, key, layout(tokens, fontDef1, 216, 0, 0), owner._text1)
        end
      end
    end
    if entry.mulchKey ~= false and entry.mulchKey ~= nil then
      local mulchName = assert(entry.mulchName, "projections name their mulches")
      for _, role in ipairs({ "mulchLaid", "mulchScattered" }) do
        local key = role .. "|" .. entry.mulchKey
        if texts.combos[key] == nil then
          local tokens = BerryPotsSurface.formatTemplate(
            assert(messages[role], "message publishes: " .. role),
            { [2] = mulchName },
            fontDef1
          )
          addLines(texts.combos, key, layout(tokens, fontDef1, 216, 0, 0), owner._text1)
        end
      end
    end
  end
end

---@param bucket table<string, unknown>
---@return table<string, unknown>
local function copyBucket(bucket)
  local copy = {}
  for key, value in pairs(bucket) do
    copy[key] = value
  end
  return copy
end

---@param owner BerryPotsPresentationResources
---@param lease table<string, unknown>
---@param projection table<string, unknown>
---@param allowance { remaining: integer }
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease, projection, allowance)
  assert(type(projection.pots) == "table", "planter projections carry their pots")
  local derived = owner._derivedAssets
  local request = assert(derived.requestBerryPots, "planter preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failStage(lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(BerryPotsCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failStage(lease, "berry pots manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")

  if lease._base == nil then
    local okBase, base = pcall(buildBase, manifest)
    if not okBase then
      return failStage(lease, tostring(base))
    end
    lease._base = base
  end
  if lease._renderer == nil then
    local okRenderer, renderer = pcall(BerryPotsSurface.newRenderer, {
      textColors = manifest.textColors,
      text1 = owner._text1,
      text4 = owner._text4,
      window = owner._window,
      frameIndex = owner._frameIndex,
      itemIcons = owner._itemIcons,
    })
    if not okRenderer then
      return failStage(lease, "berry pots renderer failed: " .. tostring(renderer))
    end
    lease._renderer = renderer
  end

  -- The selection: stable base groups overlaid with the warm
  -- committed plant subtree and this projection's species.
  local plants = {}
  for berryKey, group in pairs(lease._committedPlants) do
    plants[berryKey] = group
  end
  for _, entry in ipairs(projection.pots) do
    assert(type(entry) == "table", "planter projection entries are records")
    if entry.berryKey ~= false and entry.berryKey ~= nil then
      assert(type(entry.berryKey) == "string", "planter projections name their berry keys")
      local okPlant, group = pcall(plantDeclaration, lease, manifest, entry.berryKey)
      if not okPlant then
        return failStage(lease, tostring(group))
      end
      plants[entry.berryKey] = group
    end
  end
  local base = lease._base
  local selection = {
    backgrounds = base.backgrounds,
    common = base.common,
    listMenu = base.listMenu,
    plants = plants,
  }

  lease._stage = nil
  local scope = assert(lease._scope, "a live planter lease owns its bundle scope")
  local result = scope:prepare(selection, allowance)
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local visuals = assert(result.assets, "a ready preparation carries its prepared tree")

  local committedTexts = lease._texts
  local candidateTexts = {
    roles = copyBucket(committedTexts.roles),
    rows = copyBucket(committedTexts.rows),
    combos = copyBucket(committedTexts.combos),
    closeLabel = committedTexts.closeLabel,
  }
  local okTexts, textFailure = pcall(prepareTexts, owner, candidateTexts, manifest, projection)
  if not okTexts then
    return failStage(lease, tostring(textFailure))
  end

  local assets = {
    growth = manifest.growth,
    renderer = lease._renderer,
    visuals = visuals,
    texts = candidateTexts,
  }
  assert(type(assets.growth) == "table", "the manifest publishes its growth facts")
  local adoptedStage = false
  local stage = {
    candidate = candidate,
    assets = assets,
    plants = plants,
    texts = candidateTexts,
  }
  lease._stage = stage
  ---@return fun(): string?
  local function adopt()
    assert(not adoptedStage, "a planter candidate adopts exactly once")
    assert(lease._stage == stage, "a superseded or discarded planter candidate cannot be adopted")
    adoptedStage = true
    local retire = scope:adopt(candidate)
    lease._stage = nil
    lease._committedPlants = plants
    lease._texts = candidateTexts
    return retire
  end
  return { kind = "ready", assets = assets, adopt = adopt }
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the pots art through one bundle scope,
-- builds the stable renderer over those borrows, and commits one
-- whole asset bundle.
---@param projection table<string, unknown> detached snapshot the lease will draw
---@return table<string, unknown> lease with prepare/discard/release
function BerryPotsPresentationResources:acquire(projection)
  assert(not self._released, "planter preparation is released")
  assert(self._lease == nil, "one planter lease owns the presented lifetime")
  assert(type(projection) == "table", "planter leases snapshot their projection")
  local owner = self
  local lease = {
    _owner = owner,
    _projection = projection,
    _released = false,
    _scope = MenuVisualBundle.new(self._imagePool, self._graphics),
    _manifest = nil,
    _base = nil,
    _plantDecls = {},
    _committedPlants = {},
    _renderer = nil,
    _stage = nil,
    _texts = { roles = {}, rows = {}, combos = {} },
  }
  ---@param nextProjection table<string, unknown>?
  ---@param allowance { remaining: integer }
  ---@return table<string, unknown>
  function lease:prepare(nextProjection, allowance)
    if self._released then
      return { kind = "failed", error = "planter lease is released" }
    end
    assert(
      type(allowance) == "table"
        and type(allowance.remaining) == "number"
        and allowance.remaining >= 0
        and allowance.remaining % 1 == 0,
      "planter preparation requires the caller's shared allowance"
    )
    local effective = nextProjection or self._projection
    assert(type(effective) == "table", "planter preparation resolves its projection")
    local ok, outcome = pcall(prepareLease, owner, self, effective, allowance)
    if not ok then
      return failStage(self, tostring(outcome))
    end
    return outcome
  end
  --- Drops only the staged candidate, keeping the committed
  -- generation and the stable renderer.
  ---@return string? first cleanup failure
  function lease:discard()
    if self._released then
      return nil
    end
    return discardStage(self)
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
