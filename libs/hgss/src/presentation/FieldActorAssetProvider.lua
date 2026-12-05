-- Runtime owner of compiled field-actor visuals. It loads a sprite's definition
-- and atlas from the derived cache on first acquire, hands out one shared entry
-- per spriteId while it is referenced, and releases LÖVE resources on the last
-- release (or, for a bounded number of recently-used entries, on eviction). It
-- is the only module that turns generated actor data into LÖVE objects; nothing
-- above it may hold an Image directly.
--
-- Every load is fatal on a missing or malformed artifact: a target map must
-- never silently fall back to a placeholder visual.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldActorMesh = require("libs.hgss.src.presentation.FieldActorMesh")
local BillboardTransform = require("libs.hgss.src.presentation.BillboardTransform")
local FieldActorDraw = require("libs.hgss.src.presentation.FieldActorDraw")

---@class FieldActorAssetProvider: FieldActorAssets
---@field private _cacheFs CacheFs
---@field private _index table<string, unknown>
---@field private _known table<integer, boolean>
---@field private _graphics love.graphics
---@field private _imageAssets table<string, unknown>? session-scoped shared GPU image owner; when present every atlas resolves to a borrowed lease instead of a privately owned Image
---@field private _idleLimit integer
---@field private _entries table<integer, table<string, unknown>>
---@field private _idle integer[]
---@field private _preparing table<integer, { visual: table<string, unknown>, token: integer, ready: boolean }>
---@field private _stats table<string, unknown>
---@field new fun(cacheFs: CacheFs, opts?: table<string, unknown>): FieldActorAssetProvider
---@field index fun(self: FieldActorAssetProvider): { spriteIds: integer[] }
---@field knows fun(self: FieldActorAssetProvider, spriteId: integer): boolean
---@field resident fun(self: FieldActorAssetProvider, spriteId: integer): table<string, unknown>?
---@field acquire fun(self: FieldActorAssetProvider, spriteId: integer): table<string, unknown>
---@field prepare fun(self: FieldActorAssetProvider, spriteId: integer): boolean
---@field cancelPreparation fun(self: FieldActorAssetProvider, spriteId: integer): boolean
---@field release fun(self: FieldActorAssetProvider, spriteId: integer)
---@field stats fun(self: FieldActorAssetProvider): table<string, unknown>
---@field dispose fun(self: FieldActorAssetProvider)

local FieldActorAssetProvider = {}
FieldActorAssetProvider.__index = FieldActorAssetProvider

local DEFAULT_IDLE_LIMIT = 8

-- opts.idleLimit: how many unreferenced entries stay resident before the least
-- recently released one is disposed. opts.graphics: injectable LÖVE graphics
-- namespace for deterministic presentation-resource tests. opts.imageAssets:
-- optional session-scoped shared image owner; atlas Image lifetime follows
-- its lease while actor/mesh semantics stay unchanged.
---@param cacheFs CacheFs
---@param opts table<string, unknown>?
---@return FieldActorAssetProvider
function FieldActorAssetProvider.new(cacheFs, opts)
  assert(cacheFs, "FieldActorAssetProvider requires a CacheFs")
  opts = opts or {}
  local index = FieldActorCache.loadIndex(cacheFs)
  if type(index) ~= "table" or index.schema ~= FieldActorCache.INDEX_SCHEMA then
    Errors.raise(
      FieldErrors.FIELD_ACTOR_INDEX_UNAVAILABLE,
      "no compiled field-actor index at " .. FieldActorCache.indexPath(),
      { path = FieldActorCache.indexPath() }
    )
  end
  local known = {}
  for _, spriteId in ipairs(index.spriteIds) do
    known[spriteId] = true
  end

  local graphics = opts.graphics
  if graphics == nil then
    graphics = love and love.graphics
  end
  assert(
    graphics and graphics.newImage and graphics.newMesh and graphics.newQuad,
    "FieldActorAssetProvider requires love.graphics"
  )
  return setmetatable({
    _cacheFs = cacheFs,
    _index = index,
    _known = known,
    _graphics = graphics,
    _imageAssets = opts.imageAssets,
    _idleLimit = opts.idleLimit or DEFAULT_IDLE_LIMIT,
    _entries = {},
    _idle = {}, -- least-recently-released first
    _preparing = {}, -- spriteId -> validated visual plus outstanding atlas ticket
    _stats = { loads = 0, hits = 0, disposals = 0, evictions = 0 },
  }, FieldActorAssetProvider) --[[@as FieldActorAssetProvider]]
end

---@return { spriteIds: integer[] }
function FieldActorAssetProvider:index()
  return self._index
end

function FieldActorAssetProvider:knows(spriteId)
  return self._known[spriteId] == true
end

-- The resident entry for a referenced sprite, without touching its reference
-- count: the draw path reads what the actor set already acquired.
function FieldActorAssetProvider:resident(spriteId)
  local entry = self._entries[spriteId]
  return entry and entry.references > 0 and entry or nil
end

-- The validated generated record for one sprite. Compiled-index membership is
-- prewarm advice, not an admission test: an unindexed sprite with a published
-- visual still resolves through this same path.
local function loadVisual(self, spriteId)
  local visual = self._cacheFs:loadLua(FieldActorCache.visualPath(spriteId))
  if type(visual) ~= "table" then
    Errors.raise(
      FieldErrors.FIELD_ACTOR_VISUAL_UNAVAILABLE,
      "no " .. FieldActorCache.SCHEMA .. " definition for spriteId " .. spriteId,
      { spriteId = spriteId, path = FieldActorCache.visualPath(spriteId) }
    )
  end
  -- The guard raised for a non-table, so the published record is a table
  -- here; the assert narrows the loadLua `table?` for LuaLS.
  return assert(visual)
end

-- Enroll (or poll) one pooled atlas without waiting on the image worker.
-- Returns true once the atlas is staged so a later acquire can build the
-- entry at once; false while the worker result is still pending. One
-- sprite holds at most one outstanding ticket, and an installed entry
-- (referenced or idle) is already ready. Providers without a shared image
-- owner stay synchronous and report ready without enrolling any work.
function FieldActorAssetProvider:prepare(spriteId)
  if self._imageAssets == nil then
    return true
  end
  if self._entries[spriteId] ~= nil then
    return true
  end
  local prep = self._preparing[spriteId]
  if prep == nil then
    local visual = loadVisual(self, spriteId)
    local images = assert(self._imageAssets)
    -- Actor atlases are point-sampled, clamped like the private path.
    local token = images:request(
      visual.render.image,
      { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" },
      "demand"
    )
    prep = { visual = visual, token = token, ready = false }
    self._preparing[spriteId] = prep
  end
  local images = assert(self._imageAssets)
  local status, failure = images:poll(prep.token)
  if status == "pending" then
    return false
  end
  if status ~= "ready" then
    images:cancel(prep.token)
    self._preparing[spriteId] = nil
    Errors.raise(
      FieldErrors.FIELD_ACTOR_ATLAS_MISSING,
      "shared atlas missing for " .. prep.visual.render.image .. ": " .. tostring(failure),
      { path = prep.visual.render.image }
    )
  end
  prep.ready = true
  return true
end

-- Drop one sprite's pending (or ready-but-unconsumed) ticket without
-- touching any installed entry or reference count. Returns true when it
-- dropped outstanding interest, false when there was none to drop.
function FieldActorAssetProvider:cancelPreparation(spriteId)
  local prep = self._preparing[spriteId]
  if prep == nil then
    return false
  end
  self._preparing[spriteId] = nil
  return assert(self._imageAssets):cancel(prep.token)
end

-- Resident render bindings borrow the entry's GPU handles; per-actor slots
-- own their transform, center, scale, fog and fade. Built once at admission
-- inside the existing acquisition rollback so a template failure releases
-- the lease.

local function removeIdle(self, spriteId)
  for i, id in ipairs(self._idle) do
    if id == spriteId then
      table.remove(self._idle, i)
      return
    end
  end
end

local function disposeEntry(self, entry)
  if entry.imageLease ~= nil then
    self._imageAssets:release(entry.imageLease)
    entry.imageLease = nil
  elseif entry.image and entry.image.release then
    entry.image:release()
  end
  FieldActorMesh.release(entry.meshes)
  entry.image, entry.meshes, entry.templates = nil, nil, nil
  self._entries[entry.spriteId] = nil
  self._stats.disposals = self._stats.disposals + 1
end

-- Build one quad per atlas frame. Quads are pure geometry over the strip, so a
-- pose lookup is an index, never a rectangle computation at draw time.
local function buildQuads(self, visual, imageWidth, imageHeight)
  local newQuad = self._graphics.newQuad
  local quads = {}
  for i = 1, visual.render.frameCount do
    quads[i] = newQuad(
      (i - 1) * visual.render.frameWidth,
      0,
      visual.render.frameWidth,
      visual.render.frameHeight,
      imageWidth,
      imageHeight
    )
  end
  return quads
end

local function billboardScales(visual)
  local scales = {}
  local render = visual.render
  if render.kind ~= "staticModel" and render.geometry.baseTransform then
    local _, scale = BillboardTransform.components(render.geometry.baseTransform)
    scales[render.geometry] = scale
    if render.reflection ~= nil then
      local _, reflectionScale = BillboardTransform.components(render.reflection.geometry.baseTransform)
      scales[render.reflection.geometry] = reflectionScale
    end
  end
  return scales
end

-- Borrow one actor atlas from the session image owner under the atlas's
-- immutable sampler state (point-sampled, clamped like the private path).
-- Actor loads are synchronous, so a still-pending classification spins
-- here; predicted actor interest should already have warmed it.
local function acquireSharedAtlas(images, path)
  local token =
    images:request(path, { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }, "demand")
  local status, failure = images:poll(token)
  while status == "pending" do
    status, failure = images:poll(token)
  end
  if status ~= "ready" then
    Errors.raise(
      FieldErrors.FIELD_ACTOR_ATLAS_MISSING,
      "shared atlas missing for " .. path .. ": " .. tostring(failure),
      { path = path }
    )
  end
  return images:acquire(token)
end

local function load(self, spriteId)
  -- A session image owner lends the atlas Image for this visual identity:
  -- the entry holds the lease while it is referenced or idle-ringed and
  -- returns it with the entry's meshes on eviction. The pooled branch only
  -- runs after a ready preparation staged the ticket below, so this never
  -- waits on the image worker; actor lookup, reference, and idle-ring
  -- semantics are unchanged.
  if self._imageAssets ~= nil then
    local prep = self._preparing[spriteId]
    assert(
      prep ~= nil and prep.ready,
      "pooled actor atlas for spriteId " .. tostring(spriteId) .. " needs a ready prepare before acquire"
    )
    self._preparing[spriteId] = nil
    local images = assert(self._imageAssets)
    local lease = images:acquire(prep.token)
    local visual = prep.visual
    local entry = {
      spriteId = spriteId,
      visual = visual,
      billboardScales = billboardScales(visual),
      references = 0,
    }
    entry.imageLease = lease
    entry.image = lease.image
    local ok, err = pcall(function()
      entry.quads = buildQuads(self, visual, entry.image:getWidth(), entry.image:getHeight())
      entry.meshes = FieldActorMesh.build(self._graphics, visual)
      FieldActorDraw.prepareEntryTemplates(entry)
    end)
    if not ok then
      images:release(lease)
      entry.imageLease, entry.image, entry.templates = nil, nil, nil
      FieldActorMesh.release(entry.meshes)
      error(err, 0)
    end
    self._stats.loads = self._stats.loads + 1
    return entry
  end
  -- Published cache data is producer-validated before publication
  -- (FieldActorCacheWriter readback); runtime uses the record directly
  -- and fails at first use when it is absent.
  local visual = loadVisual(self, spriteId)

  local entry = {
    spriteId = spriteId,
    visual = visual,
    billboardScales = billboardScales(visual),
    references = 0,
  }
  local data = self._cacheFs:read(visual.render.image)
  if not data then
    Errors.raise(
      FieldErrors.FIELD_ACTOR_ATLAS_MISSING,
      "atlas missing for spriteId " .. spriteId .. ": " .. visual.render.image,
      { spriteId = spriteId, path = visual.render.image }
    )
  end
  -- A session image owner lends the atlas Image for this visual identity:
  -- the entry holds the lease while it is referenced or idle-ringed and
  -- returns it with the entry's meshes on eviction. Actor lookup,
  -- reference, and idle-ring semantics are unchanged.
  if self._imageAssets ~= nil then
    local lease = acquireSharedAtlas(assert(self._imageAssets), visual.render.image)
    entry.imageLease = lease
    entry.image = lease.image
    local ok, err = pcall(function()
      entry.quads = buildQuads(self, visual, entry.image:getWidth(), entry.image:getHeight())
      entry.meshes = FieldActorMesh.build(self._graphics, visual)
      FieldActorDraw.prepareEntryTemplates(entry)
    end)
    if not ok then
      self._imageAssets:release(lease)
      entry.imageLease, entry.image, entry.templates = nil, nil, nil
      FieldActorMesh.release(entry.meshes)
      error(err, 0)
    end
    self._stats.loads = self._stats.loads + 1
    return entry
  end
  local ok, err = pcall(function()
    entry.image = ImageDerivative.imageFromBytes(data, visual.render.image, self._graphics)
    -- DS textures are point-sampled; anything else fringes the cutout edges.
    entry.image:setFilter("nearest", "nearest")
    entry.quads = buildQuads(self, visual, entry.image:getWidth(), entry.image:getHeight())
    entry.meshes = FieldActorMesh.build(self._graphics, visual)
    FieldActorDraw.prepareEntryTemplates(entry)
  end)
  if not ok then
    if entry.image and entry.image.release then
      entry.image:release()
    end
    FieldActorMesh.release(entry.meshes)
    entry.image, entry.meshes, entry.templates = nil, nil, nil
    error(err, 0)
  end
  self._stats.loads = self._stats.loads + 1
  return entry
end

-- Acquire a shared visual. Every acquire must be matched by exactly one release.
-- Sprites absent from the compiled index still load on demand through the same
-- cache path; `knows` stays the prewarm-membership answer, not an admission test.
function FieldActorAssetProvider:acquire(spriteId)
  local entry = self._entries[spriteId]
  if entry then
    self._stats.hits = self._stats.hits + 1
    if entry.references == 0 then
      removeIdle(self, spriteId)
    end
  else
    entry = load(self, spriteId)
    self._entries[spriteId] = entry
  end
  entry.references = entry.references + 1
  return entry
end

function FieldActorAssetProvider:release(spriteId)
  local entry = self._entries[spriteId]
  if not entry then
    Errors.raise(
      FieldErrors.FIELD_ACTOR_RELEASE_UNKNOWN,
      "released spriteId " .. tostring(spriteId) .. ", which is not resident",
      { spriteId = spriteId }
    )
  end
  if entry.references == 0 then
    Errors.raise(
      FieldErrors.FIELD_ACTOR_RELEASE_UNBALANCED,
      "released spriteId " .. spriteId .. " more times than it was acquired",
      { spriteId = spriteId }
    )
  end
  entry.references = entry.references - 1
  if entry.references > 0 then
    return
  end

  self._idle[#self._idle + 1] = spriteId
  while #self._idle > self._idleLimit do
    local evicted = table.remove(self._idle, 1)
    self._stats.evictions = self._stats.evictions + 1
    disposeEntry(self, self._entries[evicted])
  end
end

function FieldActorAssetProvider:stats()
  local live, references = 0, 0
  for _, entry in pairs(self._entries) do
    live = live + 1
    references = references + entry.references
  end
  return {
    loads = self._stats.loads,
    hits = self._stats.hits,
    disposals = self._stats.disposals,
    evictions = self._stats.evictions,
    live = live,
    references = references,
    idle = #self._idle,
  }
end

function FieldActorAssetProvider:dispose()
  if self._imageAssets ~= nil then
    local images = assert(self._imageAssets)
    for _, prep in pairs(self._preparing) do
      images:cancel(prep.token)
    end
  end
  self._preparing = {}
  for _, entry in pairs(self._entries) do
    if entry.imageLease ~= nil then
      self._imageAssets:release(entry.imageLease)
      entry.imageLease = nil
    elseif entry.image and entry.image.release then
      entry.image:release()
    end
    FieldActorMesh.release(entry.meshes)
    entry.templates = nil
    self._stats.disposals = self._stats.disposals + 1
  end
  self._entries = {}
  self._idle = {}
end

return FieldActorAssetProvider
