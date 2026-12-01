-- Turns presentation-neutral actor draw records into FieldRenderer draw items.
--
-- Ordinary actor visuals are native-resolution opaque/cutout presentation
-- billboards. They carry their world-space center and base scale for the
-- presentation shader, which samples the resolved world's DS depth but does
-- not write world renderState or receive world edge marking. Static-model
-- actor parts remain world actors: they use the world projection and join the
-- world color/state and edge passes with terrain and buildings.
--
-- Pure domain module: matrix arithmetic only, no love dependency.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldActorPose = require("libs.hgss.src.presentation.FieldActorPose")
local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local FixedPoint = require("libs.math.src.FixedPoint")

local FieldActorDraw = {}

---@class FieldActorDraw.Record
---@field actorId string
---@field spriteId integer
---@field world { x: number, y: number, z: number }
---@field facing string
---@field heldOffsetFacing string? facing whose draw offset stays pinned while the drawn facing turns
---@field pose string?
---@field poseTick integer?
---@field gesturePose string?
---@field gestureTick integer?
---@field presentationScale number? transient billboard scalar, identity when omitted
---@field presentationPaletteFade integer? source RGB555 blend coefficient toward white, identity when omitted
---@field visible boolean?
---@field reflection { scaleX: number }? draws the actor's reflection at `world` with its rippling X scale

---@class FieldActorDraw.Entry
---@field visual FieldActorCache.Visual
---@field meshes table<string, unknown>?
---@field image table<string, unknown>?
---@field imageLease table<string, unknown>? pooled atlas borrow carrying the exact sampling state
---@field billboardScales table<string, unknown>?

-- Draw items carry no submission numbers: queue traversal orders every part
-- and draw in source order, positionally.

-- The identity UV-transform matrix of actor materials (actors carry no
-- texture-SRT): the renderer reads the material's texMatrix directly.
local IDENTITY_TEX_MATRIX = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
local IDENTITY_MODEL_NORMAL = Matrix3.identity()
local PALETTE_FADE_TO_WHITE = { 1, 1, 1 }

---@param entry FieldActorDraw.Entry
---@param meshIndex integer
---@param record FieldActorDraw.Record
---@return table<string, unknown>
local function requireMesh(entry, meshIndex, record)
  local mesh = entry.meshes and entry.meshes[meshIndex]
  if mesh then
    return mesh
  end
  Errors.raise(
    FieldErrors.ACTOR_DRAW_FRAME_MISSING,
    "actor "
      .. tostring(record.actorId)
      .. " selected mesh "
      .. tostring(meshIndex)
      .. ", which the resident visual does not provide",
    { actorId = record.actorId, spriteId = record.spriteId, frameIndex = meshIndex }
  )
  error("unreachable")
end

---@param matrix number[]
---@param x number
---@param y number
---@param z number
local function writeTranslation(matrix, x, y, z)
  matrix[13] = x
  matrix[14] = y
  matrix[15] = z
end

---@param item table<string, unknown>
---@param x number
---@param y number
---@param z number
---@param baseTransform number[]
---@return number[]
local function writeBillboardBase(item, x, y, z, baseTransform)
  local billboardBase = item.billboardBase
  if not billboardBase then
    billboardBase = Matrix4.multiply(Matrix4.translate(x, y, z), baseTransform)
    item.billboardBase = billboardBase
    item.transform = billboardBase
  else
    writeTranslation(billboardBase, x + baseTransform[13], y + baseTransform[14], z + baseTransform[15])
  end
  return billboardBase
end

---@param record FieldActorDraw.Record
---@param entry FieldActorDraw.Entry
---@param partIndex integer?
---@param item table<string, unknown>
---@param options { fogEnabled: boolean? }?
---@return table<string, unknown>
local function writeItem(record, entry, partIndex, item, options)
  assert(type(record) == "table" and type(record.world) == "table", "a draw record needs a world position")
  assert(type(entry) == "table" and type(entry.visual) == "table", "a draw record needs its visual asset")
  local visual = entry.visual
  local render = visual.render
  local reflection = record.reflection
  ---@type FieldActorCache.StaticPart|FieldActorCache.AtlasRender|FieldActorCache.Reflection
  local part
  if render.kind == "staticModel" then
    ---@cast render FieldActorCache.StaticRender
    assert(reflection == nil, "a static model casts no reflection")
    part = assert(render.parts[partIndex or 1])
  elseif reflection ~= nil then
    ---@cast render FieldActorCache.AtlasRender
    part = assert(render.reflection, "actor " .. tostring(record.actorId) .. " visual casts no reflection")
  else
    ---@cast render FieldActorCache.AtlasRender
    part = render
  end
  local geometry = part.geometry
  local frameIndex, poseFellBack
  local gestureOffsetX, gestureOffsetY, gestureOffsetZ = 0, 0, 0
  if record.gesturePose ~= nil then
    frameIndex = FieldActorPose.gestureFrameIndex(visual, record.gesturePose, record.gestureTick or 0)
    poseFellBack = false
    local gesture = assert(visual.gestures[record.gesturePose], "unknown gesture " .. tostring(record.gesturePose))
    gestureOffsetX = gesture.displayOffset.x
    gestureOffsetY = gesture.displayOffset.y
    gestureOffsetZ = gesture.displayOffset.z
  else
    frameIndex, poseFellBack =
      FieldActorPose.frameIndex(visual, record.facing, record.pose or "idle", record.poseTick or 0)
  end

  local x, y, z
  if reflection ~= nil then
    -- The reflection owner placed it below the object; a gesture's display
    -- offset is the source facing vector, whose X and Z it follows.
    x, y, z = record.world.x + gestureOffsetX, record.world.y, record.world.z + gestureOffsetZ
  else
    ---@cast geometry FieldActorCache.Geometry
    local anchor = geometry.anchorTiles
    local facingOffsetX, facingOffsetZ = 0, 0
    local facingOffsets = visual.idlePresentation.facingOffsets
    if facingOffsets ~= nil then
      local facingOffset = assert(facingOffsets[record.heldOffsetFacing or record.facing], "unknown draw facing")
      facingOffsetX, facingOffsetZ = facingOffset.x, facingOffset.z
    end
    x = record.world.x + gestureOffsetX + facingOffsetX + anchor.x
    y = record.world.y + gestureOffsetY + anchor.y
    z = record.world.z + gestureOffsetZ + facingOffsetZ + anchor.z
  end
  local isBillboard = render.kind ~= "staticModel"
  if isBillboard then
    ---@cast geometry FieldActorCache.AtlasGeometry|FieldActorCache.ReflectionGeometry
    item.bounds = geometry.bounds
    local billboardBase = writeBillboardBase(item, x, y, z, geometry.baseTransform)
    local billboardCenter = item.billboardCenter or {}
    billboardCenter[1] = billboardBase[13]
    billboardCenter[2] = billboardBase[14]
    billboardCenter[3] = billboardBase[15]
    item.billboardCenter = billboardCenter
    local baseScale = assert(
      entry.billboardScales and entry.billboardScales[geometry],
      "resident billboard visual is missing its precomputed scale"
    )
    local recordScale = record.presentationScale
    if recordScale == nil then
      recordScale = 1
    end
    assert(
      type(recordScale) == "number"
        and recordScale == recordScale
        and recordScale ~= math.huge
        and recordScale ~= -math.huge,
      "actor record presentation scale must be a finite scalar"
    )
    -- The item owns its scaled vector: the resident cached base is read
    -- but never mutated or aliased, so actors sharing one visual keep
    -- independent scales.
    local itemScale = item.billboardScale
    if type(itemScale) ~= "table" or itemScale == baseScale then
      itemScale = {}
      item.billboardScale = itemScale
    end
    itemScale[1] = baseScale[1] * recordScale * (reflection ~= nil and reflection.scaleX or 1)
    itemScale[2] = baseScale[2] * recordScale
    itemScale[3] = baseScale[3] * recordScale
  else
    item.bounds = nil
    if not item.transform then
      item.transform = Matrix4.translate(x, y, z)
    else
      writeTranslation(item.transform, x, y, z)
    end
    item.billboardBase = nil
    item.billboardCenter = nil
    item.billboardScale = nil
  end

  local polygon = part.polygon
  local image = entry.image
  if not isBillboard then
    ---@cast part FieldActorCache.StaticPart
    if part.textured == false then
      image = nil
    end
  end
  local material = item.material or {}
  material.image = image
  -- The pooled atlas borrow carries the exact sampling state with it:
  -- indexed pages bind their palette through the shared 3D sampler
  -- instead of rendering index bytes, while bare/eager images sample
  -- straight with no stale palette left behind.
  local atlasLease = entry.imageLease
  if image ~= nil and atlasLease ~= nil and atlasLease.kind == "r8" then
    material.palette = assert(atlasLease.palette, "indexed actor atlases carry their exact palette")
    material.indexed = true
  else
    material.palette = nil
    material.indexed = nil
  end
  material.alphaClass = part.alphaClass
  material.texMatrix = IDENTITY_TEX_MATRIX
  local paletteFade = record.presentationPaletteFade or 0
  assert(
    type(paletteFade) == "number" and paletteFade % 1 == 0 and paletteFade >= 0 and paletteFade <= 16,
    "actor palette fade must be a source coefficient in 0..16"
  )
  material.paletteFadeColor = PALETTE_FADE_TO_WHITE
  material.paletteFadeAmount = paletteFade
  item.material = material

  local meshIndex = frameIndex
  if render.kind == "staticModel" then
    meshIndex = partIndex or 1
  elseif reflection ~= nil then
    -- FieldActorMesh appends the reflection's frame meshes after the actor's.
    meshIndex = render.frameCount + frameIndex
  end
  item.mesh = requireMesh(entry, meshIndex, record)
  item.modelNormal = IDENTITY_MODEL_NORMAL
  item.billboardProjection = isBillboard
  item.alphaClass = part.alphaClass
  item.cullMode = polygon.cullMode
  item.polygonAlpha = polygon.polygonAlpha / FixedPoint.RGB5_MAX
  item.polygonMode = polygon.polygonMode
  item.lightMask = polygon.lightMask
  item.polygonId = polygon.polygonId
  item.translucentDepthWrite = polygon.translucentDepthWrite
  item.depthEqual = polygon.depthEqual
  if options ~= nil and options.fogEnabled ~= nil then
    assert(type(options.fogEnabled) == "boolean", "actor fog override must be boolean")
    item.fogEnabled = options.fogEnabled
  else
    item.fogEnabled = polygon.fogEnabled
  end
  item.center = geometry.center or item.center or { 0, geometry.bounds.height / 2, 0 }
  item.actorId = record.actorId
  item.spriteId = record.spriteId
  item.frameIndex = frameIndex
  item.poseFellBack = poseFellBack
  return item
end

-- record: an ActorDrawRecord (actorId, spriteId, world, facing, pose, poseTick).
-- entry: the resident FieldActorAssetProvider entry for that sprite.
-- partIndex: for a static model, the part to draw (1-based).
---@param record FieldActorDraw.Record
---@param entry FieldActorDraw.Entry
---@param partIndex integer?
---@return table<string, unknown>
function FieldActorDraw.item(record, entry, partIndex)
  return writeItem(record, entry, partIndex, {})
end

---@class FieldActorDrawStorage
---@field items table[]
---@field actorSlots table<string, table<string, unknown>>
---@field generation integer

-- Draw items into caller-owned storage. The storage retains one skeleton per
-- live actor and static-model part, while the returned array is compacted on
-- every call so removed or hidden actors cannot leave stale submissions.
---@param records FieldActorDraw.Record[]
---@param assetFor fun(spriteId: integer): FieldActorDraw.Entry
---@param storage FieldActorDrawStorage
---@param options { fogEnabled: boolean? }?
---@return table[]
function FieldActorDraw.itemsInto(records, assetFor, storage, options)
  assert(type(assetFor) == "function", "FieldActorDraw.itemsInto needs an asset lookup")
  assert(type(storage) == "table" and storage.items and storage.actorSlots, "FieldActorDraw storage is incomplete")
  storage.generation = (storage.generation or 0) + 1
  local generation = storage.generation
  local items = storage.items
  local itemCount = 0
  for _, record in ipairs(records) do
    if record.visible ~= false then
      local entry = assetFor(record.spriteId)
      if not entry then
        Errors.raise(
          FieldErrors.ACTOR_DRAW_VISUAL_MISSING,
          "actor " .. tostring(record.actorId) .. " has no resident visual for spriteId " .. tostring(record.spriteId),
          { actorId = record.actorId, spriteId = record.spriteId }
        )
      end
      local render = entry.visual.render
      local partCount
      if render.kind == "staticModel" then
        ---@cast render FieldActorCache.StaticRender
        partCount = #render.parts
      else
        ---@cast render FieldActorCache.AtlasRender
        partCount = 1
      end
      local actorSlots = storage.actorSlots[record.actorId]
      if not actorSlots then
        actorSlots = {}
        storage.actorSlots[record.actorId] = actorSlots
      end
      actorSlots.generation = generation
      for partIndex = 1, partCount do
        ---@type FieldActorCache.StaticPart|FieldActorCache.AtlasRender
        local part
        if render.kind == "staticModel" then
          ---@cast render FieldActorCache.StaticRender
          part = assert(render.parts[partIndex])
        else
          ---@cast render FieldActorCache.AtlasRender
          part = render
        end
        local slot = actorSlots[partIndex]
        if not slot or slot.entry ~= entry or slot.part ~= part then
          slot = { entry = entry, part = part, item = {} }
          actorSlots[partIndex] = slot
        end
        itemCount = itemCount + 1
        items[itemCount] =
          writeItem(record, entry, render.kind == "staticModel" and partIndex or nil, slot.item, options)
      end
      for partIndex = #actorSlots, partCount + 1, -1 do
        actorSlots[partIndex] = nil
      end
    elseif storage.actorSlots[record.actorId] then
      -- Keep a live hidden actor's skeleton so visibility changes do not
      -- churn its item state; it still contributes no submission this call.
      storage.actorSlots[record.actorId].generation = generation
    end
  end
  for index = #items, itemCount + 1, -1 do
    items[index] = nil
  end
  for actorId, actorSlots in pairs(storage.actorSlots) do
    if actorSlots.generation ~= generation then
      storage.actorSlots[actorId] = nil
    end
  end
  return items
end

-- Convenience wrapper over itemsInto with fresh, single-use storage. Steady
-- presentation callers hold their own storage and call itemsInto directly.
function FieldActorDraw.items(records, assetFor)
  return FieldActorDraw.itemsInto(records, assetFor, { items = {}, actorSlots = {}, generation = 0 })
end

return FieldActorDraw
