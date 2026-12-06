-- Pure render-queue builder. Traverses ordered scene parts (map, building,
-- neighbour, and actor), and partitions their draw items into opaque / cutout /
-- mixedOpaque / wireframe passes, and blended translucent/mixed-translucent
-- entries. Source order is preserved for opaque/cutout/mixedOpaque/wireframe.
-- Blended draws sort by an approximation of the DS GX_SORTMODE_AUTO automatic
-- ordering: ascending bottom screen-space Y, then ascending top screen-space
-- Y, then original submission position. Screen Y is top-down normalized
-- (0 is the top of the screen), computed from the actual draw-item geometry
-- and the current camera matrices -- never a world/view-space Y or a
-- projected center alone. The item's traversal position across ordered parts
-- is the deterministic tie-breaker for equal-extent blended draws, so the
-- queue never invents cross-group ordering. This is an explicit approximation
-- of DS auto sorting, not a claim of exact hardware ordering: the DS sorts
-- individual clipped polygons, whereas this queue sorts whole draw batches.
-- Pure domain module: no love, arithmetic only.
--
-- Queue construction validates its input contract and never mutates the
-- caller's draw records: only the five known alpha classes are accepted
-- (anything else -- including a missing class -- fails loudly instead of
-- defaulting to opaque). Mixed items appear in mixedOpaque AND in blended
-- with fragmentPass="mixed"; blended contains queue-owned wrapper records
-- {item, fragmentPass} that reference the original items. Translucent
-- items appear only in blended with fragmentPass="translucent". Blended
-- depth/source-order keys live in reusable key storage owned by the scratch;
-- the visible blended array is filled with stable wrapper references after
-- sorting a reusable integer order array, so warmed builds allocate nothing.
-- The returned queue holds original items in
-- opaque/cutout/mixedOpaque/wireframe; blended holds wrapper records.

local ffi = require("ffi")

local Errors = require("libs.errors.src.Errors")
local Matrix4 = require("libs.math.src.Matrix4")
local AlphaClassifier = require("libs.nds.src.gx.AlphaClassifier")

ffi.cdef([[
typedef struct {
  double bottomY;
  double topY;
  int32_t position;
  int32_t entryIndex;
} G4RenderSortKey;
]])

local RenderQueue = {}
local RENDER_QUEUE_UNKNOWN_ALPHA_CLASS = "RENDER_QUEUE_UNKNOWN_ALPHA_CLASS"

local INITIAL_SORT_CAPACITY = 16

-- The item's renderer-facing alpha class selects the pass directly in
-- buildInto below; no separate membership lookup precedes the branch.
-- Queue classification is the authority for the pass an item lands in;
-- the renderer receives that selected class when drawing it.

-- The projection a draw item renders through, mirroring the NDS renderer's
-- own selection: billboard-flagged and field-effect items draw through the
-- camera's field-billboard projection, everything else through the world
-- projection.
---@param item table<string, unknown>
---@param worldProjection number[]
---@param billboardProjection number[]
---@return number[]
local function projectionForItem(item, worldProjection, billboardProjection)
  if item.billboardProjection == true or item.fieldEffect ~= nil then
    return billboardProjection
  end
  return worldProjection
end

-- Project one view-space point through a projection matrix into top-down
-- normalized screen Y (0 is the top of the screen). Returns nil when the
-- point is on or behind the near plane, or when the quotient is non-finite:
-- callers fall back to coarser placement rather than producing NaN/Infinity
-- sort keys.
---@param projection number[]
---@param viewX number
---@param viewY number
---@param viewZ number
---@return number?
local function screenY(projection, viewX, viewY, viewZ)
  local clipY = projection[2] * viewX + projection[6] * viewY + projection[10] * viewZ + projection[14]
  local clipW = projection[4] * viewX + projection[8] * viewY + projection[12] * viewZ + projection[16]
  if not (clipW > 0) or clipW == math.huge then
    return nil
  end
  if clipY ~= clipY or clipY == math.huge or clipY == -math.huge then
    return nil
  end
  local y = 0.5 * (1.0 - clipY / clipW)
  if y ~= y or y == math.huge or y == -math.huge then
    return nil
  end
  return y
end

-- Project the eight corners of a model-space AABB under an ordinary world
-- transform into top-down screen-Y extents. The item transform is fused
-- through view and projection once per item -- only the clip Y/W rows of
-- the fused matrix are ever read, so every corner then costs one clip
-- quotient instead of three full point transforms. Returns the bottom
-- (largest) and top (smallest) screen Y, or nil when any corner is
-- unprojectable: a partially clipped box never contributes mirrored garbage
-- keys. Allocates nothing: the fused rows and every corner flow through
-- scalar locals.
---@param bounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
---@param transform number[]
---@param viewMatrix number[]
---@param projection number[]
---@return number? bottomY
---@return number? topY
local function worldBoundsScreenY(bounds, transform, viewMatrix, projection)
  -- Rows 2 and 4 of (projection * viewMatrix), the only rows the screen-Y
  -- quotient below ever reads. Column-major: element (row, col) of A * B
  -- is the dot of A's row against B's column.
  local m21 = projection[2] * viewMatrix[1]
    + projection[6] * viewMatrix[2]
    + projection[10] * viewMatrix[3]
    + projection[14] * viewMatrix[4]
  local m22 = projection[2] * viewMatrix[5]
    + projection[6] * viewMatrix[6]
    + projection[10] * viewMatrix[7]
    + projection[14] * viewMatrix[8]
  local m23 = projection[2] * viewMatrix[9]
    + projection[6] * viewMatrix[10]
    + projection[10] * viewMatrix[11]
    + projection[14] * viewMatrix[12]
  local m24 = projection[2] * viewMatrix[13]
    + projection[6] * viewMatrix[14]
    + projection[10] * viewMatrix[15]
    + projection[14] * viewMatrix[16]
  local m41 = projection[4] * viewMatrix[1]
    + projection[8] * viewMatrix[2]
    + projection[12] * viewMatrix[3]
    + projection[16] * viewMatrix[4]
  local m42 = projection[4] * viewMatrix[5]
    + projection[8] * viewMatrix[6]
    + projection[12] * viewMatrix[7]
    + projection[16] * viewMatrix[8]
  local m43 = projection[4] * viewMatrix[9]
    + projection[8] * viewMatrix[10]
    + projection[12] * viewMatrix[11]
    + projection[16] * viewMatrix[12]
  local m44 = projection[4] * viewMatrix[13]
    + projection[8] * viewMatrix[14]
    + projection[12] * viewMatrix[15]
    + projection[16] * viewMatrix[16]
  -- Fold the item transform through: rows 2 and 4 of the fused matrix.
  local n21 = m21 * transform[1] + m22 * transform[2] + m23 * transform[3] + m24 * transform[4]
  local n22 = m21 * transform[5] + m22 * transform[6] + m23 * transform[7] + m24 * transform[8]
  local n23 = m21 * transform[9] + m22 * transform[10] + m23 * transform[11] + m24 * transform[12]
  local n24 = m21 * transform[13] + m22 * transform[14] + m23 * transform[15] + m24 * transform[16]
  local n41 = m41 * transform[1] + m42 * transform[2] + m43 * transform[3] + m44 * transform[4]
  local n42 = m41 * transform[5] + m42 * transform[6] + m43 * transform[7] + m44 * transform[8]
  local n43 = m41 * transform[9] + m42 * transform[10] + m43 * transform[11] + m44 * transform[12]
  local n44 = m41 * transform[13] + m42 * transform[14] + m43 * transform[15] + m44 * transform[16]
  local lowY, highY = math.huge, -math.huge
  for ix = 0, 1 do
    local cornerX = ix == 0 and bounds.minX or bounds.maxX
    for iy = 0, 1 do
      local cornerY = iy == 0 and bounds.minY or bounds.maxY
      for iz = 0, 1 do
        local cornerZ = iz == 0 and bounds.minZ or bounds.maxZ
        local clipY = n21 * cornerX + n22 * cornerY + n23 * cornerZ + n24
        local clipW = n41 * cornerX + n42 * cornerY + n43 * cornerZ + n44
        if not (clipW > 0) or clipW == math.huge then
          return nil
        end
        if clipY ~= clipY or clipY == math.huge or clipY == -math.huge then
          return nil
        end
        local y = 0.5 * (1.0 - clipY / clipW)
        if y ~= y or y == math.huge or y == -math.huge then
          return nil
        end
        if y < lowY then
          lowY = y
        end
        if y > highY then
          highY = y
        end
      end
    end
  end
  return highY, lowY
end

-- Project the eight corners of a billboard-local AABB through the same
-- camera-facing placement the renderer draws: the billboard center into view
-- space, plus each corner scaled by the billboard axes. Mirrors the vertex
-- bound the map shader bends (viewCenter + vertex * billboardScale) under
-- the item's selected projection. Returns bottom/top screen Y, or nil when
-- any corner is unprojectable. Allocates nothing.
---@param item table<string, unknown>
---@param bounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
---@param viewMatrix number[]
---@param projection number[]
---@return number? bottomY
---@return number? topY
local function billboardBoundsScreenY(item, bounds, viewMatrix, projection)
  local billboardCenter = assert(item.billboardCenter, "billboard item requires billboardCenter")
  local billboardScale = assert(item.billboardScale, "billboard item requires billboardScale")
  local centerX, centerY, centerZ =
    Matrix4.transformPoint(viewMatrix, billboardCenter[1], billboardCenter[2], billboardCenter[3])
  local lowY, highY = math.huge, -math.huge
  for ix = 0, 1 do
    local cornerX = ix == 0 and bounds.minX or bounds.maxX
    for iy = 0, 1 do
      local cornerY = iy == 0 and bounds.minY or bounds.maxY
      for iz = 0, 1 do
        local cornerZ = iz == 0 and bounds.minZ or bounds.maxZ
        local y = screenY(
          projection,
          centerX + cornerX * billboardScale[1],
          centerY + cornerY * billboardScale[2],
          centerZ + cornerZ * billboardScale[3]
        )
        if y == nil then
          return nil
        end
        if y < lowY then
          lowY = y
        end
        if y > highY then
          highY = y
        end
      end
    end
  end
  return highY, lowY
end

-- Project the item's model-space center through its live placement: an
-- ordinary world transform, or the camera-facing billboard placement when
-- the item carries one. Returns nil when the center is unprojectable.
---@param item table<string, unknown>
---@param viewMatrix number[]
---@param projection number[]
---@return number?
local function projectCenterY(item, viewMatrix, projection)
  local center = assert(item.center, "render item requires a model-space center")
  local viewX, viewY, viewZ
  if item.billboardCenter ~= nil then
    local billboardCenter = assert(item.billboardCenter, "billboard item requires billboardCenter")
    local billboardScale = assert(item.billboardScale, "billboard item requires billboardScale")
    local centerX, centerY, centerZ =
      Matrix4.transformPoint(viewMatrix, billboardCenter[1], billboardCenter[2], billboardCenter[3])
    viewX = centerX + center[1] * billboardScale[1]
    viewY = centerY + center[2] * billboardScale[2]
    viewZ = centerZ + center[3] * billboardScale[3]
  else
    local transform = assert(item.transform, "render item requires a transform")
    local worldX, worldY, worldZ = Matrix4.transformPoint(transform, center[1], center[2], center[3])
    viewX, viewY, viewZ = Matrix4.transformPoint(viewMatrix, worldX, worldY, worldZ)
  end
  return screenY(projection, viewX, viewY, viewZ)
end

-- The blended sort keys of one draw item: projected screen-Y extents of its
-- cached model-space AABB under the live camera, falling back to the
-- projected model-space center (identical top and bottom keys) when the item
-- carries no AABB, and to a deterministic top-of-screen constant when even
-- the center is unprojectable -- never the old view-Z sort. The fallback
-- stays deterministic, and clipped geometry is culled by the GPU regardless
-- of its queue position.
---@param item table<string, unknown>
---@param viewMatrix number[]
---@param worldProjection number[]
---@param billboardProjection number[]
---@return number bottomY
---@return number topY
local function sortScreenBounds(item, viewMatrix, worldProjection, billboardProjection)
  -- Exact clipped native extents computed by the primitive producer win
  -- over the unprojected model box: the shared native pass stays exact
  -- while the fallback below keeps every other consumer unchanged.
  local projected = item.projectedBounds
  if type(projected) == "table" then
    local topY, bottomY = projected.topY, projected.bottomY
    if type(topY) == "number" and type(bottomY) == "number" and topY == topY and bottomY == bottomY then
      return bottomY, topY
    end
  end
  local projection = projectionForItem(item, worldProjection, billboardProjection)
  local bounds = item.sortBounds
  local bottomY, topY
  if bounds ~= nil then
    if item.billboardCenter ~= nil then
      bottomY, topY = billboardBoundsScreenY(item, bounds, viewMatrix, projection)
    else
      bottomY, topY = worldBoundsScreenY(bounds, assert(item.transform), viewMatrix, projection)
    end
  end
  if bottomY == nil or topY == nil then
    local centerY = projectCenterY(item, viewMatrix, projection)
    if centerY ~= nil then
      bottomY, topY = centerY, centerY
    else
      bottomY, topY = 0.0, 0.0
    end
  end
  return bottomY, topY
end

local function clear(items)
  for i = #items, 1, -1 do
    items[i] = nil
  end
end

---@class RenderQueueScratch
---@field opaque table[]
---@field cutout table[]
---@field mixedOpaque table[]
---@field wireframe table[]
---@field blended table[]
---@field opaqueOrder table[]
---@field sortMode string "auto" keeps automatic screen-Y translucent sorting; "manual" preserves native submission order for translucent polygons and publishes one ordered opaque sequence
---@field _blendedEntries table[]
---@field _opaqueEntries table[]
---@field _opaqueKeys table[]
---@field _sortKeys ffi.cdata*
---@field _sortOrder number[]
---@field _sortCompare fun(leftIndex: number, rightIndex: number): boolean
---@field _sortCapacity integer
---@field _auto RenderQueue.RetainedAuto? private retained automatic partition, visibility, and camera state
---@field _retainedFresh boolean? the last retained build reused the passes and order untouched
---@field _retainedStable boolean? the last retained build proved every nonempty lane

-- The only supported scratch constructor. Allocates the five pass arrays,
-- unsorted wrapper storage, the initial key buffer, the reusable order array,
-- and one comparator that reads the scratch key buffer dynamically so later
-- capacity growth cannot leave it pointing at stale storage. The optional
-- manual mode keeps native translucent submission order and publishes one
-- ordered opaque sequence for the shared native pass; absence keeps the
-- field default exactly.
---@param opts { sortMode: string }? optional manual sort selection
---@return RenderQueueScratch
function RenderQueue.newScratch(opts)
  local sortMode = "auto"
  if opts ~= nil then
    assert(type(opts) == "table", "render queue scratch options are a record")
    assert(opts.sortMode == "manual", "render queue scratch knows the manual sort mode")
    sortMode = "manual"
  end
  local scratch = {
    opaque = {},
    cutout = {},
    mixedOpaque = {},
    wireframe = {},
    blended = {},
    opaqueOrder = {},
    sortMode = sortMode,
    _blendedEntries = {},
    _opaqueEntries = {},
    _opaqueKeys = {},
    _sortKeys = ffi.new("G4RenderSortKey[?]", INITIAL_SORT_CAPACITY),
    _sortOrder = {},
    _sortCapacity = INITIAL_SORT_CAPACITY,
  }
  ---@param leftIndex number
  ---@param rightIndex number
  ---@return boolean
  local function sortCompare(leftIndex, rightIndex)
    local keys = scratch._sortKeys
    local left = keys[leftIndex - 1]
    local right = keys[rightIndex - 1]
    if left.bottomY ~= right.bottomY then
      return left.bottomY < right.bottomY
    end
    if left.topY ~= right.topY then
      return left.topY < right.topY
    end
    return left.position < right.position
  end
  scratch._sortCompare = sortCompare
  return scratch
end

-- Grow the key buffer geometrically when the blended count exceeds capacity.
-- Copies the keys written so far in the current build so mid-build growth
-- preserves earlier entries.
---@param scratch RenderQueueScratch
---@param needed integer
local function ensureSortCapacity(scratch, needed)
  if needed <= scratch._sortCapacity then
    return
  end
  local grown = scratch._sortCapacity * 2
  if grown < needed then
    grown = needed
  end
  local replacement = ffi.new("G4RenderSortKey[?]", grown)
  local keys = scratch._sortKeys
  for index = 0, needed - 2 do
    replacement[index] = keys[index]
  end
  scratch._sortKeys = replacement
  scratch._sortCapacity = grown
end

-- Finite-number guard shared by the conservative bounds below: a
-- non-finite extent can never prove an item out of the frustum.
---@param value unknown
---@return boolean
local function finiteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Whether the queue may conservatively bound this item in world space:
-- rigid affine placement plus a finite model-space box, and never a
-- billboard, field effect, or otherwise camera-facing record whose
-- projection the world frustum cannot enclose. Mirrors the coverage
-- owner's boundable-slot rule at this seam without borrowing its module.
---@param item table<string, unknown>
---@return boolean
local function boundableItem(item)
  if item.billboardCenter ~= nil or item.billboardProjection == true or item.fieldEffect ~= nil then
    return false
  end
  -- Straddle bend transforms displace leading vertices outside the rigid
  -- model-space envelope, so straddled items stay in unbounded runs even
  -- when their bind-space box looks cullable (outdoor/GX predicates agree).
  if item.straddle ~= nil then
    return false
  end
  local model = item.sortBounds
  if type(model) ~= "table" then
    return false
  end
  ---@cast model { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
  if
    not finiteNumber(model.minX)
    or not finiteNumber(model.maxX)
    or not finiteNumber(model.minY)
    or not finiteNumber(model.maxY)
    or not finiteNumber(model.minZ)
    or not finiteNumber(model.maxZ)
  then
    return false
  end
  local transform = item.transform
  if type(transform) ~= "table" or #transform ~= 16 then
    return false
  end
  ---@cast transform number[]
  for _, value in ipairs(transform) do
    if not finiteNumber(value) then
      return false
    end
  end
  return transform[4] == 0 and transform[8] == 0 and transform[12] == 0 and transform[16] == 1
end

-- Expands a world-space envelope over an item's transformed model box.
-- Allocates nothing: every corner flows through scalar locals.
---@param item table<string, unknown>
---@param bounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
local function expandItemWorldBounds(item, bounds)
  local model = assert(item.sortBounds, "a bounded item carries its model-space box")
  local transform = assert(item.transform, "a bounded item carries its world transform")
  ---@cast model { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
  ---@cast transform number[]
  for ix = 0, 1 do
    local cornerX = ix == 0 and model.minX or model.maxX
    for iy = 0, 1 do
      local cornerY = iy == 0 and model.minY or model.maxY
      for iz = 0, 1 do
        local cornerZ = iz == 0 and model.minZ or model.maxZ
        local wx, wy, wz = Matrix4.transformPoint(transform, cornerX, cornerY, cornerZ)
        if wx < bounds.minX then
          bounds.minX = wx
        end
        if wx > bounds.maxX then
          bounds.maxX = wx
        end
        if wy < bounds.minY then
          bounds.minY = wy
        end
        if wy > bounds.maxY then
          bounds.maxY = wy
        end
        if wz < bounds.minZ then
          bounds.minZ = wz
        end
        if wz > bounds.maxZ then
          bounds.maxZ = wz
        end
      end
    end
  end
end

-- Projects one world-space point into clip coordinates under the actual
-- camera. Returns nil when any quotient is non-finite: callers keep the
-- enclosing geometry instead of culling on garbage.
---@param viewMatrix number[]
---@param projection number[]
---@param x number
---@param y number
---@param z number
---@return number? clipX
---@return number? clipY
---@return number? clipZ
---@return number? clipW
local function clipCoords(viewMatrix, projection, x, y, z)
  local viewX, viewY, viewZ = Matrix4.transformPoint(viewMatrix, x, y, z)
  local clipX = projection[1] * viewX + projection[5] * viewY + projection[9] * viewZ + projection[13]
  local clipY = projection[2] * viewX + projection[6] * viewY + projection[10] * viewZ + projection[14]
  local clipZ = projection[3] * viewX + projection[7] * viewY + projection[11] * viewZ + projection[15]
  local clipW = projection[4] * viewX + projection[8] * viewY + projection[12] * viewZ + projection[16]
  if not finiteNumber(clipX) or not finiteNumber(clipY) or not finiteNumber(clipZ) or not finiteNumber(clipW) then
    return nil
  end
  return clipX, clipY, clipZ, clipW
end

-- Edge-resolve padding as a fraction of clip W: culling only claims a
-- plane when every corner clears it by this margin, so wireframe and edge
-- pixels near the viewport fringe survive.
local CULL_OUTSIDE_PAD = 0.02

-- Conservative hierarchical rejection: true only when all eight box
-- corners lie strictly outside one identical homogeneous clip plane.
-- Any corner on or behind the near plane, any non-finite quotient, any
-- straddle, and any intersecting box returns false (keep).
---@param bounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
---@param viewMatrix number[]
---@param projection number[]
---@return boolean
local function boxOutsideFrustum(bounds, viewMatrix, projection)
  local outsideLeft, outsideRight = true, true
  local outsideBottom, outsideTop = true, true
  local outsideNear, outsideFar = true, true
  for ix = 0, 1 do
    local cornerX = ix == 0 and bounds.minX or bounds.maxX
    for iy = 0, 1 do
      local cornerY = iy == 0 and bounds.minY or bounds.maxY
      for iz = 0, 1 do
        local cornerZ = iz == 0 and bounds.minZ or bounds.maxZ
        local clipX, clipY, clipZ, clipW = clipCoords(viewMatrix, projection, cornerX, cornerY, cornerZ)
        if clipX == nil or clipY == nil or clipZ == nil or clipW == nil then
          return false
        end
        ---@cast clipX number
        ---@cast clipY number
        ---@cast clipZ number
        ---@cast clipW number
        if not (clipW > 0) then
          return false
        end
        local pad = CULL_OUTSIDE_PAD * clipW
        if clipX >= -clipW - pad then
          outsideLeft = false
        end
        if clipX <= clipW + pad then
          outsideRight = false
        end
        if clipY >= -clipW - pad then
          outsideBottom = false
        end
        if clipY <= clipW + pad then
          outsideTop = false
        end
        if clipZ >= -clipW - pad then
          outsideNear = false
        end
        if clipZ <= clipW + pad then
          outsideFar = false
        end
        if
          not outsideLeft
          and not outsideRight
          and not outsideBottom
          and not outsideTop
          and not outsideNear
          and not outsideFar
        then
          return false
        end
      end
    end
  end
  return outsideLeft or outsideRight or outsideBottom or outsideTop or outsideNear or outsideFar
end

-- Per-build classification state shared by the fresh and retained paths,
-- so both select passes through one branch chain.
---@class RenderQueue.ClassifyState
---@field scratch RenderQueueScratch
---@field viewMatrix number[]
---@field worldProjection number[]
---@field billboardProjection number[]
---@field manual boolean
---@field blendedCount integer
---@field opaqueCount integer
---@field capacity integer

---@param scratch RenderQueueScratch
---@param viewMatrix number[]
---@param worldProjection number[]
---@param billboardProjection number[]
---@return RenderQueue.ClassifyState
local function newClassifyState(scratch, viewMatrix, worldProjection, billboardProjection)
  return {
    scratch = scratch,
    viewMatrix = viewMatrix,
    worldProjection = worldProjection,
    billboardProjection = billboardProjection,
    manual = scratch.sortMode == "manual",
    blendedCount = 0,
    opaqueCount = 0,
    capacity = scratch._sortCapacity,
  }
end

-- Records one opaque/cutout/wireframe item for the shared manual
-- sequence with its native bottom/top extents and submission position.
-- Exact clipped native extents win; otherwise the unprojected model box
-- carries the native Y order (never a projected screen-Y resort); items
-- without any box fall back to the projected center like the auto path.
---@param state RenderQueue.ClassifyState
---@param item table<string, unknown>
---@param fragmentPass string
---@param position integer
local function noteOpaque(state, item, fragmentPass, position)
  local scratch = state.scratch
  local opaqueUnsorted = scratch._opaqueEntries
  local opaqueKeys = scratch._opaqueKeys
  state.opaqueCount = state.opaqueCount + 1
  local entry = opaqueUnsorted[state.opaqueCount]
  if entry == nil then
    entry = {}
    opaqueUnsorted[state.opaqueCount] = entry
  end
  entry.item = item
  entry.fragmentPass = fragmentPass
  local bottomY, topY
  local projected = item.projectedBounds
  if
    type(projected) == "table"
    and type(projected.topY) == "number"
    and type(projected.bottomY) == "number"
    and projected.topY == projected.topY
    and projected.bottomY == projected.bottomY
  then
    bottomY, topY = projected.bottomY, projected.topY
  elseif type(item.sortBounds) == "table" then
    bottomY, topY = item.sortBounds.minY, item.sortBounds.maxY
  else
    bottomY, topY = sortScreenBounds(item, state.viewMatrix, state.worldProjection, state.billboardProjection)
  end
  local key = opaqueKeys[state.opaqueCount]
  if key == nil then
    key = {}
    opaqueKeys[state.opaqueCount] = key
  end
  key.bottomY, key.topY, key.position, key.entryIndex = bottomY, topY, position, state.opaqueCount
end

-- One branch chain on the item's renderer-facing class: no separate
-- membership lookup precedes the pass selection. Only the five known
-- classes land in a pass; anything else fails loudly here.
---@param state RenderQueue.ClassifyState
---@param item table<string, unknown>
---@param position integer
local function classifyOne(state, item, position)
  local scratch = state.scratch
  local mode = item.alphaClass
  if mode == AlphaClassifier.OPAQUE then
    scratch.opaque[#scratch.opaque + 1] = item
    if state.manual then
      noteOpaque(state, item, AlphaClassifier.OPAQUE, position)
    end
  elseif mode == AlphaClassifier.CUTOUT then
    scratch.cutout[#scratch.cutout + 1] = item
    if state.manual then
      noteOpaque(state, item, AlphaClassifier.CUTOUT, position)
    end
  elseif mode == AlphaClassifier.MIXED then
    scratch.mixedOpaque[#scratch.mixedOpaque + 1] = item
    state.blendedCount = state.blendedCount + 1
    if state.blendedCount > state.capacity then
      ensureSortCapacity(scratch, state.blendedCount)
      state.capacity = scratch._sortCapacity
    end
    local entry = scratch._blendedEntries[state.blendedCount]
    if entry == nil then
      entry = {}
      scratch._blendedEntries[state.blendedCount] = entry
    end
    entry.item = item
    entry.fragmentPass = AlphaClassifier.MIXED
    local bottomY, topY = sortScreenBounds(item, state.viewMatrix, state.worldProjection, state.billboardProjection)
    local key = scratch._sortKeys[state.blendedCount - 1]
    key.bottomY = bottomY
    key.topY = topY
    key.position = position
    key.entryIndex = state.blendedCount
  elseif mode == AlphaClassifier.TRANSLUCENT then
    state.blendedCount = state.blendedCount + 1
    if state.blendedCount > state.capacity then
      ensureSortCapacity(scratch, state.blendedCount)
      state.capacity = scratch._sortCapacity
    end
    local entry = scratch._blendedEntries[state.blendedCount]
    if entry == nil then
      entry = {}
      scratch._blendedEntries[state.blendedCount] = entry
    end
    entry.item = item
    entry.fragmentPass = AlphaClassifier.TRANSLUCENT
    local bottomY, topY = sortScreenBounds(item, state.viewMatrix, state.worldProjection, state.billboardProjection)
    local key = scratch._sortKeys[state.blendedCount - 1]
    key.bottomY = bottomY
    key.topY = topY
    key.position = position
    key.entryIndex = state.blendedCount
  elseif mode == AlphaClassifier.WIREFRAME then
    scratch.wireframe[#scratch.wireframe + 1] = item
    if state.manual then
      noteOpaque(state, item, AlphaClassifier.WIREFRAME, position)
    end
  else
    Errors.raise(
      RENDER_QUEUE_UNKNOWN_ALPHA_CLASS,
      "render item has unknown alpha class " .. tostring(mode),
      { alphaClass = mode }
    )
  end
end

-- Sorts the blended wrappers accumulated in the scratch by the automatic
-- screen-Y rule and publishes them; manual scratches preserve native
-- submission order instead.
---@param state RenderQueue.ClassifyState
local function publishSorted(state)
  local scratch = state.scratch
  local blended = scratch.blended
  local unsorted = scratch._blendedEntries
  local order = scratch._sortOrder
  local blendedCount = state.blendedCount
  for index = 1, blendedCount do
    order[index] = index
  end
  for index = #order, blendedCount + 1, -1 do
    order[index] = nil
  end
  if blendedCount > 1 and not state.manual then
    table.sort(order, scratch._sortCompare)
  end
  -- Order indexes double as unsorted-entry indexes: key slot i always
  -- describes entry i, so the sorted order maps directly to wrappers.
  for rank = 1, blendedCount do
    blended[rank] = unsorted[order[rank]]
  end
  for index = #blended, blendedCount + 1, -1 do
    blended[index] = nil
  end
end

-- Publishes the shared manual opaque sequence ordered by ascending
-- bottom/top native extents with source submission as the tie breaker;
-- the default mode publishes no sequence and traverses the current
-- passes exactly.
---@param state RenderQueue.ClassifyState
local function publishManualSequence(state)
  local scratch = state.scratch
  local opaqueOrder = scratch.opaqueOrder
  local opaqueUnsorted = scratch._opaqueEntries
  local opaqueKeys = scratch._opaqueKeys
  local opaqueCount = state.opaqueCount
  if state.manual then
    local sequence = {}
    for index = 1, opaqueCount do
      sequence[index] = index
    end
    table.sort(sequence, function(leftIndex, rightIndex)
      local left, right = opaqueKeys[leftIndex], opaqueKeys[rightIndex]
      if left.bottomY ~= right.bottomY then
        return left.bottomY < right.bottomY
      end
      if left.topY ~= right.topY then
        return left.topY < right.topY
      end
      return left.position < right.position
    end)
    for rank = 1, opaqueCount do
      opaqueOrder[rank] = opaqueUnsorted[sequence[rank]]
    end
    for index = #opaqueOrder, opaqueCount + 1, -1 do
      opaqueOrder[index] = nil
    end
    for index = #opaqueUnsorted, opaqueCount + 1, -1 do
      opaqueUnsorted[index] = nil
    end
    for index = #opaqueKeys, opaqueCount + 1, -1 do
      opaqueKeys[index] = nil
    end
  else
    for index = #opaqueOrder, 1, -1 do
      opaqueOrder[index] = nil
    end
  end
end

-- Recomputes the automatic blended order from the retained wrapper
-- entries after a camera move that left membership and visibility
-- unchanged. Positions ride in the retained sort keys, so no
-- classification reruns.
---@param scratch RenderQueueScratch
---@param viewMatrix number[]
---@param worldProjection number[]
---@param billboardProjection number[]
local function resortRetained(scratch, viewMatrix, worldProjection, billboardProjection)
  local blended = scratch.blended
  local unsorted = scratch._blendedEntries
  local count = #blended
  local keys = scratch._sortKeys
  for entryIndex = 1, count do
    local entry = unsorted[entryIndex]
    local bottomY, topY = sortScreenBounds(entry.item, viewMatrix, worldProjection, billboardProjection)
    local key = keys[entryIndex - 1]
    key.bottomY = bottomY
    key.topY = topY
    key.entryIndex = entryIndex
  end
  local order = scratch._sortOrder
  for index = 1, count do
    order[index] = index
  end
  for index = #order, count + 1, -1 do
    order[index] = nil
  end
  if count > 1 then
    table.sort(order, scratch._sortCompare)
  end
  for rank = 1, count do
    blended[rank] = unsorted[order[rank]]
  end
end

-- One retained lane's derived state: ordered membership snapshots plus
-- the current partition and its surviving visible sequence.
---@class RenderQueue.RetainedLane
---@field identity unknown owning producer identity of the last partition
---@field renderRevision number|boolean last observed content revision
---@field membershipRevision number|boolean last observed membership revision
---@field perItem boolean last observed per-item revision mode
---@field ids table[] ordered item identities of the last partition
---@field classes unknown[] ordered alpha classes of the last partition
---@field revs (number|boolean)[] ordered per-item revisions of the last partition
---@field groups table[] partition groups { items: table[], bounds: { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }|nil, visible: boolean }
---@field groupOwners table[] borrowed group identities for owner-supplied partitions
---@field groupRevs table[] borrowed group content revisions for owner-supplied partitions
---@field groupMemberships table[] borrowed group membership revisions for owner-supplied partitions
---@field visItems table[] surviving visible items in lane order
---@field visPositions integer[] lane-relative positions of the surviving items
---@field hasPartition boolean

-- Private retained automatic state: one lane record per ordered lane
-- plus the last camera the visibility and sort were computed under.
---@class RenderQueue.RetainedAuto
---@field lanes RenderQueue.RetainedLane[]
---@field view number[] last camera view values
---@field worldProjection number[] last world projection values
---@field billboardProjection number[] last billboard projection values
---@field haveCamera boolean
---@field passesValid boolean current passes match the cached partition and visibility
---@field stable boolean last build proved every nonempty lane

---@param scratch RenderQueueScratch
---@return RenderQueue.RetainedAuto
local function retainedAuto(scratch)
  local auto = scratch._auto
  if auto == nil then
    auto = {
      lanes = {},
      view = {},
      worldProjection = {},
      billboardProjection = {},
      haveCamera = false,
      passesValid = false,
      stable = false,
    }
    scratch._auto = auto
  end
  return auto
end

---@param lane RenderQueue.RetainedLane
local function clearLaneSnapshots(lane)
  clear(lane.ids)
  clear(lane.classes)
  clear(lane.revs)
  clear(lane.groups)
  clear(lane.groupOwners)
  clear(lane.groupRevs)
  clear(lane.groupMemberships)
  clear(lane.visItems)
  clear(lane.visPositions)
  lane.hasPartition = false
end

---@param auto RenderQueue.RetainedAuto
---@param index integer
---@return RenderQueue.RetainedLane
local function retainedLane(auto, index)
  local lane = auto.lanes[index]
  if lane == nil then
    lane = {
      identity = nil,
      renderRevision = false,
      membershipRevision = false,
      perItem = false,
      ids = {},
      classes = {},
      revs = {},
      groups = {},
      groupOwners = {},
      groupRevs = {},
      groupMemberships = {},
      visItems = {},
      visPositions = {},
      hasPartition = false,
    }
    auto.lanes[index] = lane
  end
  return lane
end

-- Compares two 16-element matrices by value, never by array identity.
---@param cached number[]
---@param live number[]
---@return boolean
local function matrixValuesEqual(cached, live)
  for index = 1, 16 do
    if cached[index] ~= live[index] then
      return false
    end
  end
  return true
end

---@param cached number[]
---@param live number[]
local function copyMatrixValues(cached, live)
  for index = 1, 16 do
    cached[index] = live[index]
  end
end

---@param lane RenderQueue.RetainedLane
local function clearLaneGroupOwners(lane)
  clear(lane.groupOwners)
  clear(lane.groupRevs)
  clear(lane.groupMemberships)
end

-- Rebuilds a derived partition from the current lane items: contiguous
-- boundable runs form bounded groups with cached transformed envelopes,
-- everything else forms unbounded groups that always stay visible.
---@param lane RenderQueue.RetainedLane
---@param items table[]
local function rebuildDerivedPartition(lane, items)
  clear(lane.groups)
  clearLaneGroupOwners(lane)
  local runStart = nil
  local uncertain = nil
  local function pushBounded(runEnd)
    local groupItems = {}
    for index = assert(runStart), runEnd do
      groupItems[#groupItems + 1] = items[index]
    end
    local bounds = {
      minX = math.huge,
      maxX = -math.huge,
      minY = math.huge,
      maxY = -math.huge,
      minZ = math.huge,
      maxZ = -math.huge,
    }
    for _, item in ipairs(groupItems) do
      expandItemWorldBounds(item, bounds)
    end
    lane.groups[#lane.groups + 1] = { items = groupItems, bounds = bounds, visible = true }
    runStart = nil
  end
  for index, item in ipairs(items) do
    if boundableItem(item) then
      if uncertain ~= nil then
        lane.groups[#lane.groups + 1] = { items = uncertain, bounds = nil, visible = true }
        uncertain = nil
      end
      if runStart == nil then
        runStart = index
      end
    else
      if runStart ~= nil then
        pushBounded(index - 1)
      end
      if uncertain == nil then
        uncertain = {}
      end
      uncertain[#uncertain + 1] = item
    end
  end
  if runStart ~= nil then
    pushBounded(#items)
  end
  if uncertain ~= nil then
    lane.groups[#lane.groups + 1] = { items = uncertain, bounds = nil, visible = true }
  end
end

---@param lane RenderQueue.RetainedLane
---@param items table[]
local function fillAllVisible(lane, items)
  clearLaneSnapshots(lane)
  for index, item in ipairs(items) do
    lane.visItems[index] = item
    lane.visPositions[index] = index
  end
end

-- Adopts an owner-supplied group partition only when its concatenation
-- exactly reproduces the flat lane items in order; otherwise the caller
-- falls back to one unbounded group so nothing is culled on a mismatch.
---@param lane RenderQueue.RetainedLane
---@param items table[]
---@param groups table[]
---@return boolean adopted
local function adoptBorrowedGroups(lane, items, groups)
  clear(lane.groups)
  clearLaneGroupOwners(lane)
  local cursor = 0
  for _, group in ipairs(groups) do
    if type(group) ~= "table" or type(group.items) ~= "table" then
      return false
    end
    for _, item in ipairs(group.items) do
      cursor = cursor + 1
      if items[cursor] ~= item then
        return false
      end
    end
    lane.groups[#lane.groups + 1] = { items = group.items, bounds = group.bounds, visible = true }
    lane.groupOwners[#lane.groupOwners + 1] = group
    lane.groupRevs[#lane.groupRevs + 1] = group.renderRevision
    lane.groupMemberships[#lane.groupMemberships + 1] = group.membershipRevision
  end
  if cursor ~= #items then
    return false
  end
  return true
end

-- Records the partition the next build compares against: owner
-- identity/revisions, ordered item identities/classes (plus per-item
-- revisions in per-item mode), and the borrowed group observations.
---@param lane RenderQueue.RetainedLane
---@param items table[]
---@param meta table<string, unknown>
---@param perItem boolean
local function snapshotLane(lane, items, meta, perItem)
  lane.identity = meta.identity
  lane.renderRevision = meta.renderRevision
  lane.membershipRevision = meta.membershipRevision
  lane.perItem = perItem
  clear(lane.ids)
  clear(lane.classes)
  clear(lane.revs)
  for _, item in ipairs(items) do
    lane.ids[#lane.ids + 1] = item
    lane.classes[#lane.classes + 1] = item.alphaClass
    lane.revs[#lane.revs + 1] = perItem and item.renderRevision or false
  end
  lane.hasPartition = true
end

-- Whether the cached partition still describes the current lane inputs:
-- same mode, same owner revisions, same borrowed group observations, then
-- same ordered identities/classes (and per-item revisions). Trusted group
-- partitions validate through owner/group revisions first: the flat walk
-- is skipped when the borrowed groups already prove membership and
-- content, since adoption verified the ordered partition.
---@param lane RenderQueue.RetainedLane
---@param items table[]
---@param meta table<string, unknown>
---@param perItem boolean
---@return boolean
local function snapshotsMatch(lane, items, meta, perItem)
  if not lane.hasPartition then
    return false
  end
  if lane.perItem ~= perItem then
    return false
  end
  if not perItem then
    if lane.identity ~= meta.identity then
      return false
    end
    if lane.renderRevision ~= meta.renderRevision then
      return false
    end
    if lane.membershipRevision ~= meta.membershipRevision then
      return false
    end
  end
  local groups = meta.groups
  if groups ~= nil then
    if #lane.groupOwners ~= #groups then
      return false
    end
    for groupIndex, group in ipairs(groups) do
      if lane.groupOwners[groupIndex] ~= group then
        return false
      end
      if lane.groupRevs[groupIndex] ~= group.renderRevision then
        return false
      end
      if lane.groupMemberships[groupIndex] ~= group.membershipRevision then
        return false
      end
    end
    -- Adoption verified the ordered partition behind these owner/group
    -- revisions; the flat identity walk below is redundant for trusted
    -- group owners and is skipped to keep steady frames cheap.
    if not perItem then
      return #lane.ids == #items
    end
  elseif #lane.groupOwners ~= 0 then
    return false
  end
  if #lane.ids ~= #items then
    return false
  end
  for index, item in ipairs(items) do
    if lane.ids[index] ~= item then
      return false
    end
    if lane.classes[index] ~= item.alphaClass then
      return false
    end
    if perItem and lane.revs[index] ~= item.renderRevision then
      return false
    end
  end
  return true
end

-- Whether the cached partition still describes current membership and
-- classification, ignoring content-only render revisions: same mode, same
-- owner identity/membership, same borrowed group owners/memberships and
-- same ordered identities/classes. Used to retain the ordered partition
-- when only pixel-affecting content changed.
---@param lane RenderQueue.RetainedLane
---@param items table[]
---@param meta table<string, unknown>
---@param perItem boolean
---@return boolean membershipMatches
local function membershipMatches(lane, items, meta, perItem)
  if not lane.hasPartition then
    return false
  end
  if lane.perItem ~= perItem then
    return false
  end
  if not perItem then
    if lane.identity ~= meta.identity then
      return false
    end
    if lane.membershipRevision ~= meta.membershipRevision then
      return false
    end
  else
    for _, item in ipairs(items) do
      if type(item.renderRevision) ~= "number" then
        return false
      end
    end
  end
  local groups = meta.groups
  if groups ~= nil then
    if #lane.groupOwners ~= #groups then
      return false
    end
    for groupIndex, group in ipairs(groups) do
      if lane.groupOwners[groupIndex] ~= group then
        return false
      end
      if lane.groupMemberships[groupIndex] ~= group.membershipRevision then
        return false
      end
    end
    -- Membership needs the ordered flat identities/classes: same group
    -- owners alone do not prove the concatenation still matches after
    -- in-place owner edits. This walk retains the partition without
    -- rebuilding it; it is cheaper than reclassification.
    if #lane.ids ~= #items then
      return false
    end
    for index, item in ipairs(items) do
      if lane.ids[index] ~= item then
        return false
      end
      if lane.classes[index] ~= item.alphaClass then
        return false
      end
    end
    return true
  end
  if #lane.groupOwners ~= 0 then
    return false
  end
  if #lane.ids ~= #items then
    return false
  end
  for index, item in ipairs(items) do
    if lane.ids[index] ~= item then
      return false
    end
    if lane.classes[index] ~= item.alphaClass then
      return false
    end
  end
  return true
end

-- Re-evaluates every bounded group's frustum membership under the live
-- camera; unbounded groups always stay visible. Returns true when any
-- group's visibility flipped.
---@param lane RenderQueue.RetainedLane
---@param viewMatrix number[]
---@param worldProjection number[]
---@return boolean flipped
local function refreshGroupVisibility(lane, viewMatrix, worldProjection)
  local flipped = false
  for _, group in ipairs(lane.groups) do
    local visible = true
    if group.bounds ~= nil then
      visible = not boxOutsideFrustum(group.bounds, viewMatrix, worldProjection)
    end
    if group.visible ~= visible then
      group.visible = visible
      flipped = true
    end
  end
  return flipped
end

-- Rebuilds the flat surviving visible sequence with lane-relative
-- positions, so culled items keep consuming their original traversal
-- slots for the blended tie break.
---@param lane RenderQueue.RetainedLane
local function rebuildVisibleItems(lane)
  clear(lane.visItems)
  clear(lane.visPositions)
  local cursor = 0
  for _, group in ipairs(lane.groups) do
    for _, item in ipairs(group.items) do
      cursor = cursor + 1
      if group.visible then
        lane.visItems[#lane.visItems + 1] = item
        lane.visPositions[#lane.visPositions + 1] = cursor
      end
    end
  end
end

-- Refreshes one retained lane against its current items and metadata.
-- Returns dirty when the lane inputs are unprovable (volatile nonempty
-- content or items without a trustworthy revision), changed when the
-- pass arrays must be rebuilt for this lane, and contentChanged when only
-- pixel-affecting content changed while the ordered partition and
-- classification stayed valid (the caller still rerasters and re-sorts).
---@param lane RenderQueue.RetainedLane
---@param items table[]
---@param meta table<string, unknown>|nil
---@param viewMatrix number[]
---@param worldProjection number[]
---@param cameraChanged boolean true when the camera geometry moved since the last build
---@return boolean dirty
---@return boolean changed
---@return boolean contentChanged
local function refreshRetainedLane(lane, items, meta, viewMatrix, worldProjection, cameraChanged)
  local volatile = meta == nil or meta.volatile == true
  local perItem = meta ~= nil and meta.perItem == true
  -- An owner lane is provable through its own revisions, or through the
  -- borrowed group revisions when it carries a group partition (the flat
  -- lane revisions are then redundant with the per-group observations).
  local ownerComplete = meta ~= nil
    and meta.identity ~= nil
    and (meta.groups ~= nil or (type(meta.renderRevision) == "number" and type(meta.membershipRevision) == "number"))
  if not volatile and not perItem and not ownerComplete then
    volatile = true
  end
  if volatile then
    if #items == 0 then
      local hadVisible = #lane.visItems ~= 0
      clearLaneSnapshots(lane)
      return false, hadVisible, false
    end
    fillAllVisible(lane, items)
    return true, true, false
  end
  if perItem then
    for _, item in ipairs(items) do
      if type(item.renderRevision) ~= "number" then
        fillAllVisible(lane, items)
        return true, true, false
      end
    end
  end
  ---@cast meta table<string, unknown>
  if #items == 0 then
    local hadVisible = #lane.visItems ~= 0
    clearLaneSnapshots(lane)
    snapshotLane(lane, items, meta, perItem)
    return false, hadVisible, false
  end
  if snapshotsMatch(lane, items, meta, perItem) then
    -- When neither group membership/bounds nor the camera moved, the
    -- retained visibility result stays valid with no projection work.
    if cameraChanged == false then
      return false, false, false
    end
    local flipped = refreshGroupVisibility(lane, viewMatrix, worldProjection)
    if flipped then
      rebuildVisibleItems(lane)
    end
    return false, flipped, false
  end
  -- Content-only change: ordered membership and alpha classes still match,
  -- only render revisions moved. Borrowed lanes retain their partition but
  -- adopt the owner's current bounds and re-evaluate visibility on the
  -- union of camera and content changes. Derived lanes carry no per-group
  -- content revisions and no owner bounds, so any content change rebuilds
  -- the partition conservatively (geometry may have moved or flipped
  -- boundability) instead of reusing stale boxes.
  if membershipMatches(lane, items, meta, perItem) then
    local groups = meta.groups
    if groups == nil then
      rebuildDerivedPartition(lane, items)
      snapshotLane(lane, items, meta, perItem)
      refreshGroupVisibility(lane, viewMatrix, worldProjection)
      rebuildVisibleItems(lane)
      return false, true, false
    end
    local changedGroups = {}
    for groupIndex, group in ipairs(groups) do
      if lane.groupRevs[groupIndex] ~= group.renderRevision then
        changedGroups[groupIndex] = true
      end
    end
    -- Adopt the new content revisions and the owner's current bounds
    -- references: the owner may replace a bounds table or set nil
    -- without a membership change, and retaining the obsolete box
    -- would cull through the wrong volume.
    lane.renderRevision = meta.renderRevision
    lane.membershipRevision = meta.membershipRevision
    for groupIndex, group in ipairs(groups) do
      lane.groupRevs[groupIndex] = group.renderRevision
      lane.groupMemberships[groupIndex] = group.membershipRevision
      lane.groups[groupIndex].bounds = group.bounds
    end
    if perItem then
      clear(lane.revs)
      for _, item in ipairs(items) do
        lane.revs[#lane.revs + 1] = item.renderRevision
      end
    end
    -- Camera and content invalidation are independent inputs, not
    -- alternatives: a moved camera re-projects every bounded group even
    -- when unrelated content changed in the same frame.
    local flipped = false
    if cameraChanged then
      flipped = refreshGroupVisibility(lane, viewMatrix, worldProjection)
      if flipped then
        rebuildVisibleItems(lane)
      end
    else
      for groupIndex, group in ipairs(lane.groups) do
        if changedGroups[groupIndex] then
          local visible = true
          if group.bounds ~= nil then
            visible = not boxOutsideFrustum(group.bounds, viewMatrix, worldProjection)
          end
          if group.visible ~= visible then
            group.visible = visible
            flipped = true
          end
        end
      end
      if flipped then
        rebuildVisibleItems(lane)
      end
    end
    if flipped then
      return false, true, false
    end
    return false, false, true
  end
  if meta.groups ~= nil then
    if not adoptBorrowedGroups(lane, items, meta.groups) then
      clear(lane.groups)
      clearLaneGroupOwners(lane)
      lane.groups[1] = { items = items, bounds = nil, visible = true }
    end
  else
    rebuildDerivedPartition(lane, items)
  end
  snapshotLane(lane, items, meta, perItem)
  refreshGroupVisibility(lane, viewMatrix, worldProjection)
  rebuildVisibleItems(lane)
  return false, true, false
end

-- Shared empty lane for missing parts entries: never mutated.
local EMPTY_LANE = {}

-- Retained automatic build: partitions the trusted ordered lanes,
-- conservatively culls proven-out-of-frustum groups, and retains the
-- ordered pass arrays and blended order until relevant membership,
-- class, visibility, or camera-geometry inputs change.
---@param parts table[][]
---@param viewMatrix number[]
---@param worldProjection number[]
---@param billboardProjection number[]
---@param scratch RenderQueueScratch
---@param retained table<string, unknown>
---@return RenderQueueScratch
local function buildRetained(parts, viewMatrix, worldProjection, billboardProjection, scratch, retained)
  local auto = retainedAuto(scratch)
  local cameraChanged = not auto.haveCamera
    or not matrixValuesEqual(auto.view, viewMatrix)
    or not matrixValuesEqual(auto.worldProjection, worldProjection)
    or not matrixValuesEqual(auto.billboardProjection, billboardProjection)
  local lanes = {}
  if type(retained) == "table" and type(retained.lanes) == "table" then
    lanes = retained.lanes
  end
  local laneCount = #parts
  if #lanes > laneCount then
    laneCount = #lanes
  end
  local stable = true
  local reclassify = false
  local contentChanged = false
  for index = 1, laneCount do
    local items = parts[index]
    if items == nil then
      items = EMPTY_LANE
    end
    local lane = retainedLane(auto, index)
    local meta = lanes[index]
    if meta ~= nil and type(meta) ~= "table" then
      meta = nil
    end
    ---@cast meta table<string, unknown>|nil
    local dirty, changed, content = refreshRetainedLane(lane, items, meta, viewMatrix, worldProjection, cameraChanged)
    if dirty then
      stable = false
    end
    if changed then
      reclassify = true
    end
    if content then
      contentChanged = true
    end
  end
  for index = #auto.lanes, laneCount + 1, -1 do
    auto.lanes[index] = nil
  end
  auto.stable = stable
  if cameraChanged then
    copyMatrixValues(auto.view, viewMatrix)
    copyMatrixValues(auto.worldProjection, worldProjection)
    copyMatrixValues(auto.billboardProjection, billboardProjection)
    auto.haveCamera = true
  end
  if not reclassify and auto.passesValid then
    if not cameraChanged and not contentChanged then
      scratch._retainedFresh = true
      scratch._retainedStable = stable
      return scratch
    end
    -- Content-only changes reuse the pass arrays but still need a fresh
    -- blended sort (geometry may have moved) and a reraster, exactly like
    -- a camera move without reclassification.
    resortRetained(scratch, viewMatrix, worldProjection, billboardProjection)
    scratch._retainedFresh = false
    scratch._retainedStable = stable
    return scratch
  end
  local state = newClassifyState(scratch, viewMatrix, worldProjection, billboardProjection)
  clear(scratch.opaque)
  clear(scratch.cutout)
  clear(scratch.mixedOpaque)
  clear(scratch.wireframe)
  local position = 0
  for index = 1, laneCount do
    local lane = auto.lanes[index]
    local items = parts[index]
    if items == nil then
      items = EMPTY_LANE
    end
    local base = position
    for visibleIndex = 1, #lane.visItems do
      classifyOne(state, lane.visItems[visibleIndex], base + lane.visPositions[visibleIndex])
    end
    position = base + #items
  end
  publishSorted(state)
  publishManualSequence(state)
  auto.passesValid = true
  scratch._retainedFresh = false
  scratch._retainedStable = stable
  return scratch
end

-- One retained lane's trusted input descriptor: the ordered world lane's
-- owner identity and revisions (or per-item revisions for actor lanes),
-- the borrowed group partition when one exists, and an explicit volatile
-- mark for lanes without a trustworthy current revision.
---@class RenderQueue.RetainedLaneInput
---@field identity unknown|nil owning producer identity
---@field renderRevision number|nil owner content revision
---@field membershipRevision number|nil owner membership revision
---@field groups table[]|nil borrowed ordered groups { items: table[], bounds: { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }|nil, renderRevision: number, membershipRevision: number }
---@field perItem boolean|nil compare per-item revisions instead of owner revisions
---@field volatile boolean|nil nonempty content is unprovable

-- Build into renderer-owned scratch storage. Parts are traversed in source
-- order and share one submission position sequence, including across part
-- boundaries. The scratch arrays retain their identities across calls.
-- Mixed items appear in both mixedOpaque and blended. Blended contains
-- queue-owned wrapper records referencing the original items. The caller
-- supplies the live camera matrices: the view plus the world and
-- field-billboard projections the renderer draws through, so blended keys
-- measure the projected screen-Y extents the DS auto-sort rule orders by.
-- The optional retained descriptor carries one trusted lane record per
-- ordered part; the retained path then partitions those lanes,
-- conservatively culls proven-out-of-frustum groups, and reuses the
-- ordered pass arrays and blended order until relevant membership, class,
-- visibility, or camera-geometry inputs change. Manual scratches always
-- take the fresh path, preserving native submission order and culling
-- nothing.
---@param parts table[][]
---@param viewMatrix number[]
---@param worldProjection number[]
---@param billboardProjection number[]
---@param scratch RenderQueueScratch
---@param retained table<string, unknown>|nil optional retained automatic descriptor with a `lanes` array
---@return RenderQueueScratch
function RenderQueue.buildInto(parts, viewMatrix, worldProjection, billboardProjection, scratch, retained)
  if retained ~= nil and scratch.sortMode ~= "manual" then
    return buildRetained(parts, viewMatrix, worldProjection, billboardProjection, scratch, retained)
  end
  local opaque = scratch.opaque
  local cutout = scratch.cutout
  local mixedOpaque = scratch.mixedOpaque
  local wireframe = scratch.wireframe
  assert(opaque and cutout and mixedOpaque and wireframe and scratch.blended, "render queue scratch is incomplete")
  assert(
    scratch._blendedEntries
      and scratch._sortKeys
      and scratch._sortOrder
      and scratch._sortCompare
      and scratch._sortCapacity,
    "render queue scratch is incomplete"
  )
  assert(scratch.opaqueOrder and scratch._opaqueEntries and scratch._opaqueKeys, "render queue scratch is incomplete")
  local state = newClassifyState(scratch, viewMatrix, worldProjection, billboardProjection)

  clear(opaque)
  clear(cutout)
  clear(mixedOpaque)
  clear(wireframe)

  local position = 0
  for _, part in ipairs(parts) do
    for _, item in ipairs(part) do
      position = position + 1
      classifyOne(state, item, position)
    end
  end

  publishSorted(state)
  publishManualSequence(state)
  if scratch._auto ~= nil then
    scratch._auto.passesValid = false
  end
  scratch._retainedFresh = false
  scratch._retainedStable = false
  return scratch
end

-- Borrowed read of the last retained automatic build: whether the pass
-- arrays and blended order were reused untouched, and whether every
-- nonempty lane carried provable inputs.
---@param scratch RenderQueueScratch
---@return boolean fresh
---@return boolean stable
function RenderQueue.retainedStatus(scratch)
  return scratch._retainedFresh == true, scratch._retainedStable == true
end

-- Drops retained automatic state and its borrowed owner references, so a
-- disposed renderer never pins coverage or scene records.
---@param scratch RenderQueueScratch
function RenderQueue.clearRetained(scratch)
  scratch._auto = nil
  scratch._retainedFresh = false
  scratch._retainedStable = false
end

return RenderQueue
