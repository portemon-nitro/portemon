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
---@field templates table<string, unknown>? immutable resident render bindings

-- Draw items carry no submission numbers: queue traversal orders every part
-- and draw in source order, positionally.

-- The identity UV-transform matrix of actor materials (actors carry no
-- texture-SRT): the renderer reads the material's texMatrix directly.
local IDENTITY_TEX_MATRIX = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
local IDENTITY_MODEL_NORMAL = Matrix3.identity()
local PALETTE_FADE_TO_WHITE = { 1, 1, 1 }

-- Immutable render bindings for one resident visual. Templates borrow the
-- entry's GPU handles and compiled records; per-actor slots own their
-- transform, center, scale, fog and fade. The visual record stays immutable
-- while resident, so templates are built once and reused until the entry is
-- replaced or released.
---@param entry FieldActorDraw.Entry
---@return table<string, unknown>
function FieldActorDraw.prepareEntryTemplates(entry)
  if entry.templates ~= nil then
    return entry.templates
  end
  assert(type(entry) == "table" and type(entry.visual) == "table", "template preparation needs a resident visual")
  local visual = entry.visual
  local render = assert(visual.render, "resident actor visual carries no render record")
  local prepared = FieldActorPose.prepare(visual)
  local function missingFrame(meshIndex)
    Errors.raise(
      FieldErrors.ACTOR_DRAW_FRAME_MISSING,
      "sprite "
        .. tostring(visual.spriteId)
        .. " selected mesh "
        .. tostring(meshIndex)
        .. ", which the resident visual does not provide",
      { spriteId = visual.spriteId, frameIndex = meshIndex }
    )
    error("unreachable")
  end
  local function materialFor(textured)
    local image = entry.image
    if textured == false then
      image = nil
    end
    if image ~= nil and entry.imageLease ~= nil and entry.imageLease.kind == "r8" then
      assert(entry.imageLease.palette, "indexed actor atlases carry their exact palette")
      return { image = image, palette = entry.imageLease.palette, indexed = true }
    end
    return { image = image, palette = nil, indexed = nil }
  end
  if render.kind == "staticModel" then
    assert(type(render.parts) == "table" and #render.parts > 0, "resident static visual carries no parts")
    local parts = {}
    for index, part in ipairs(render.parts) do
      assert(type(part.geometry) == "table", "resident static part carries no geometry")
      assert(type(part.polygon) == "table", "resident static part carries no polygon state")
      assert(part.alphaClass ~= nil, "resident static part carries no alpha class")
      local mesh = entry.meshes and entry.meshes[index]
      if not mesh then
        missingFrame(index)
      end
      parts[index] = {
        mesh = mesh,
        geometry = part.geometry,
        polygon = part.polygon,
        alphaClass = part.alphaClass,
        textured = part.textured,
        material = materialFor(part.textured),
      }
    end
    entry.templates = { prepared = prepared, parts = parts, isStatic = true, frameCount = #parts }
    return entry.templates
  end
  local geometry = assert(render.geometry, "resident billboard visual carries no geometry")
  assert(
    geometry.baseTransform and geometry.anchorTiles and geometry.bounds,
    "resident billboard geometry is incomplete"
  )
  assert(
    type(render.frameCount) == "number" and render.frameCount >= 1,
    "resident billboard visual carries no frame count"
  )
  assert(type(render.polygon) == "table", "resident billboard visual carries no polygon state")
  assert(render.alphaClass ~= nil, "resident billboard visual carries no alpha class")
  local baseScale = assert(
    entry.billboardScales and entry.billboardScales[geometry],
    "resident billboard visual is missing its precomputed scale"
  )
  local material = materialFor(true)
  local frames = {}
  for index = 1, render.frameCount do
    local mesh = entry.meshes and entry.meshes[index]
    if not mesh then
      missingFrame(index)
    end
    frames[index] = {
      mesh = mesh,
      polygon = render.polygon,
      alphaClass = render.alphaClass,
      geometry = geometry,
      baseScale = baseScale,
    }
  end
  local reflectionFrames = nil
  if render.reflection ~= nil then
    local reflection = render.reflection
    ---@cast reflection FieldActorCache.Reflection
    assert(type(reflection.geometry) == "table", "resident reflection carries no geometry")
    assert(reflection.geometry.baseTransform, "resident reflection geometry is incomplete")
    assert(type(reflection.polygon) == "table", "resident reflection carries no polygon state")
    assert(reflection.alphaClass ~= nil, "resident reflection carries no alpha class")
    local reflectionScale = assert(
      entry.billboardScales and entry.billboardScales[reflection.geometry],
      "resident reflection is missing its precomputed scale"
    )
    for index = 1, render.frameCount do
      local mesh = entry.meshes and entry.meshes[render.frameCount + index]
      if not mesh then
        missingFrame(render.frameCount + index)
      end
      reflectionFrames = reflectionFrames or {}
      reflectionFrames[index] = {
        mesh = mesh,
        polygon = reflection.polygon,
        alphaClass = reflection.alphaClass,
        geometry = reflection.geometry,
        baseScale = reflectionScale,
      }
    end
  end
  local facingOffsets = visual.idlePresentation and visual.idlePresentation.facingOffsets or nil
  entry.templates = {
    prepared = prepared,
    frames = frames,
    reflectionFrames = reflectionFrames,
    material = material,
    isStatic = false,
    frameCount = render.frameCount,
    facingOffsets = facingOffsets,
  }
  return entry.templates
end

---@param entry FieldActorDraw.Entry
---@return table<string, unknown>
local function ensureTemplates(entry)
  assert(type(entry) == "table" and type(entry.visual) == "table", "a draw record needs its visual asset")
  if entry.templates == nil then
    FieldActorDraw.prepareEntryTemplates(entry)
  end
  return assert(entry.templates)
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

---@param recordScale unknown
---@return number
local function checkScale(recordScale)
  if recordScale == nil then
    return 1
  end
  assert(
    type(recordScale) == "number"
      and recordScale == recordScale
      and recordScale ~= math.huge
      and recordScale ~= -math.huge,
    "actor record presentation scale must be a finite scalar"
  )
  return recordScale
end

---@param paletteFade unknown
---@return integer
local function checkFade(paletteFade)
  if paletteFade == nil then
    return 0
  end
  assert(
    type(paletteFade) == "number" and paletteFade % 1 == 0 and paletteFade >= 0 and paletteFade <= 16,
    "actor palette fade must be a source coefficient in 0..16"
  )
  return paletteFade
end

---@param isReflection boolean
---@param record FieldActorDraw.Record
---@return number
local function checkReflectionScale(isReflection, record)
  if not isReflection then
    return 1
  end
  local scaleX = record.reflection.scaleX
  assert(
    type(scaleX) == "number" and scaleX == scaleX and scaleX ~= math.huge and scaleX ~= -math.huge,
    "reflection scale must be a finite scalar"
  )
  return scaleX
end

---@param fogOverride unknown
---@param fallback boolean
---@return boolean
local function resolveFog(fogOverride, fallback)
  if fogOverride ~= nil then
    assert(type(fogOverride) == "boolean", "actor fog override must be boolean")
    return fogOverride
  end
  return fallback
end

-- Resolves one record's selected frame through the resident prepared lookup.
-- Pose choice happens once per record; static parts share that selection.
---@param record FieldActorDraw.Record
---@param visual FieldActorCache.Visual
---@param prepared table<FieldActorCache.Pose, FieldActorPose.Lookup>
---@return integer frameIndex
---@return boolean fellBack
---@return number gestureOffsetX
---@return number gestureOffsetY
---@return number gestureOffsetZ
local function selectFrame(record, visual, prepared)
  if record.gesturePose ~= nil then
    local frameIndex = FieldActorPose.gestureFrameIndex(visual, record.gesturePose, record.gestureTick or 0, prepared)
    local gesture = assert(visual.gestures[record.gesturePose], "unknown gesture " .. tostring(record.gesturePose))
    return frameIndex, false, gesture.displayOffset.x, gesture.displayOffset.y, gesture.displayOffset.z
  end
  local frameIndex, fellBack =
    FieldActorPose.frameIndex(visual, record.facing, record.pose or "idle", record.poseTick or 0, prepared)
  return frameIndex, fellBack, 0, 0, 0
end

---@param record FieldActorDraw.Record
---@param visual FieldActorCache.Visual
---@param geometry FieldActorCache.Geometry
---@param facingOffsets table<string, { x: number, z: number }>?
---@param gestureOffsetX number
---@param gestureOffsetY number
---@param gestureOffsetZ number
---@param isReflection boolean
---@return number x
---@return number y
---@return number z
local function computePlacement(
  record,
  visual,
  geometry,
  facingOffsets,
  gestureOffsetX,
  gestureOffsetY,
  gestureOffsetZ,
  isReflection
)
  if isReflection then
    return record.world.x + gestureOffsetX, record.world.y, record.world.z + gestureOffsetZ
  end
  local anchor = geometry.anchorTiles
  local facingOffsetX, facingOffsetZ = 0, 0
  local offsets = facingOffsets or (visual.idlePresentation and visual.idlePresentation.facingOffsets)
  if offsets ~= nil then
    local facingOffset = assert(offsets[record.heldOffsetFacing or record.facing], "unknown draw facing")
    facingOffsetX, facingOffsetZ = facingOffset.x, facingOffset.z
  end
  return record.world.x + gestureOffsetX + facingOffsetX + anchor.x,
    record.world.y + gestureOffsetY + anchor.y,
    record.world.z + gestureOffsetZ + facingOffsetZ + anchor.z
end

-- Writes every field for a freshly bound template. The template supplies the
-- resident mesh, polygon state and material constants; the record supplies the
-- mutable placement, scale, fade and identity.
local function writeFullItem(
  item,
  record,
  template,
  residentMaterial,
  geometry,
  frameIndex,
  fellBack,
  x,
  y,
  z,
  options,
  isStatic,
  isReflection
)
  local isBillboard = not isStatic
  if isBillboard then
    item.bounds = geometry.bounds
    item.billboardBase = nil
    local billboardBase = writeBillboardBase(item, x, y, z, geometry.baseTransform)
    local billboardCenter = item.billboardCenter or {}
    billboardCenter[1] = billboardBase[13]
    billboardCenter[2] = billboardBase[14]
    billboardCenter[3] = billboardBase[15]
    item.billboardCenter = billboardCenter
    local recordScale = checkScale(record.presentationScale)
    local reflectionScaleX = checkReflectionScale(isReflection, record)
    local baseScale = template.baseScale
    local itemScale = item.billboardScale
    if type(itemScale) ~= "table" or itemScale == baseScale then
      itemScale = {}
      item.billboardScale = itemScale
    end
    itemScale[1] = baseScale[1] * recordScale * reflectionScaleX
    itemScale[2] = baseScale[2] * recordScale
    itemScale[3] = baseScale[3] * recordScale
  else
    item.bounds = nil
    item.transform = Matrix4.translate(x, y, z)
    item.billboardBase = nil
    item.billboardCenter = nil
    item.billboardScale = nil
  end
  local polygon = template.polygon
  local material = item.material or {}
  -- The pooled atlas borrow carries the exact sampling state with it:
  -- indexed pages bind their palette through the shared 3D sampler
  -- instead of rendering index bytes, while bare/eager images sample
  -- straight with no stale palette left behind.
  material.image = residentMaterial.image
  material.palette = residentMaterial.palette
  material.indexed = residentMaterial.indexed
  material.alphaClass = template.alphaClass
  material.texMatrix = IDENTITY_TEX_MATRIX
  local paletteFade = checkFade(record.presentationPaletteFade)
  material.paletteFadeColor = PALETTE_FADE_TO_WHITE
  material.paletteFadeAmount = paletteFade
  item.material = material
  item.mesh = template.mesh
  item.modelNormal = IDENTITY_MODEL_NORMAL
  item.billboardProjection = isBillboard
  item.alphaClass = template.alphaClass
  item.cullMode = polygon.cullMode
  item.polygonAlpha = polygon.polygonAlpha / FixedPoint.RGB5_MAX
  item.polygonMode = polygon.polygonMode
  item.lightMask = polygon.lightMask
  item.polygonId = polygon.polygonId
  item.translucentDepthWrite = polygon.translucentDepthWrite
  item.depthEqual = polygon.depthEqual
  local fogOverride = options ~= nil and options.fogEnabled or nil
  if options ~= nil and options.fogEnabled ~= nil then
    fogOverride = options.fogEnabled
  end
  item.fogEnabled = resolveFog(fogOverride, polygon.fogEnabled)
  item.center = geometry.center or { 0, geometry.bounds.height / 2, 0 }
  item.actorId = record.actorId
  item.spriteId = record.spriteId
  item.frameIndex = frameIndex
  item.poseFellBack = fellBack
end

---@param record FieldActorDraw.Record
---@param entry FieldActorDraw.Entry
---@param partIndex integer?
---@param item table<string, unknown>
---@param options { fogEnabled: boolean? }?
---@return table<string, unknown>
local function writeItem(record, entry, partIndex, item, options)
  assert(type(record) == "table" and type(record.world) == "table", "a draw record needs a world position")
  local templates = ensureTemplates(entry)
  local visual = entry.visual
  local render = visual.render
  local isReflection = record.reflection ~= nil
  if render.kind == "staticModel" then
    assert(record.reflection == nil, "a static model casts no reflection")
  end
  local frameIndex, fellBack, gestureOffsetX, gestureOffsetY, gestureOffsetZ =
    selectFrame(record, visual, templates.prepared)
  local isStatic = render.kind == "staticModel"
  local template, geometry, residentMaterial
  if isStatic then
    local resolved = partIndex or 1
    template = assert(templates.parts[resolved], "unknown static part " .. tostring(resolved))
    geometry = template.geometry
    residentMaterial = template.material
  elseif isReflection then
    assert(templates.reflectionFrames ~= nil, "actor " .. tostring(record.actorId) .. " visual casts no reflection")
    template = assert(templates.reflectionFrames[frameIndex], "unknown reflection frame")
    geometry = template.geometry
    residentMaterial = templates.material
  else
    template = assert(templates.frames[frameIndex], "unknown atlas frame")
    geometry = template.geometry
    residentMaterial = templates.material
  end
  local x, y, z = computePlacement(
    record,
    visual,
    geometry,
    templates.facingOffsets,
    gestureOffsetX,
    gestureOffsetY,
    gestureOffsetZ,
    isReflection
  )
  writeFullItem(
    item,
    record,
    template,
    residentMaterial,
    geometry,
    frameIndex,
    fellBack,
    x,
    y,
    z,
    options,
    isStatic,
    isReflection
  )
  item.renderRevision = 1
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
-- Static template fields resolve once per binding; unchanged draws keep their
-- item, material and transform identity and only advance `renderRevision`
-- when a pixel-affecting value actually changes.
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
      local templates = ensureTemplates(entry)
      local render = entry.visual.render
      local isStatic = render.kind == "staticModel"
      if isStatic then
        assert(record.reflection == nil, "a static model casts no reflection")
      end
      local frameIndex, fellBack, gestureOffsetX, gestureOffsetY, gestureOffsetZ =
        selectFrame(record, entry.visual, templates.prepared)
      local partCount
      if isStatic then
        partCount = #templates.parts
      else
        partCount = 1
      end
      local actorSlots = storage.actorSlots[record.actorId]
      if not actorSlots then
        actorSlots = {}
        storage.actorSlots[record.actorId] = actorSlots
      end
      actorSlots.generation = generation
      for partIndex = 1, partCount do
        local part
        local template
        local geometry
        local residentMaterial
        local isReflection = record.reflection ~= nil
        if isStatic then
          part = assert(render.parts[partIndex])
          template = assert(templates.parts[partIndex])
          geometry = template.geometry
          residentMaterial = template.material
        elseif isReflection then
          part = render
          assert(
            templates.reflectionFrames ~= nil,
            "actor " .. tostring(record.actorId) .. " visual casts no reflection"
          )
          template = assert(templates.reflectionFrames[frameIndex])
          geometry = template.geometry
          residentMaterial = templates.material
        else
          part = render
          template = assert(templates.frames[frameIndex])
          geometry = template.geometry
          residentMaterial = templates.material
        end
        local slot = actorSlots[partIndex]
        if type(slot) ~= "table" or slot.item == nil then
          slot = nil
        end
        if slot == nil or slot.entry ~= entry or slot.part ~= part then
          local item = (slot and slot.item) or {}
          -- A replaced visual or part rebinds the slot: clear stale
          -- projection-specific state so the full write below cannot leak
          -- the previous template's vectors into the new binding.
          if slot ~= nil and slot.entry ~= entry then
            item.billboardBase = nil
            item.billboardCenter = nil
            item.billboardScale = nil
            item.transform = nil
            item.center = nil
          end
          local x, y, z = computePlacement(
            record,
            entry.visual,
            geometry,
            templates.facingOffsets,
            gestureOffsetX,
            gestureOffsetY,
            gestureOffsetZ,
            isReflection
          )
          writeFullItem(
            item,
            record,
            template,
            residentMaterial,
            geometry,
            frameIndex,
            fellBack,
            x,
            y,
            z,
            options,
            isStatic,
            isReflection
          )
          local revision = ((slot and slot.renderRevision) or 0) + 1
          slot = {
            entry = entry,
            part = part,
            template = template,
            item = item,
            renderRevision = revision,
            last = {
              x = x,
              y = y,
              z = z,
              recordScale = checkScale(record.presentationScale),
              reflectionScaleX = checkReflectionScale(isReflection, record),
              fade = checkFade(record.presentationPaletteFade),
              fog = item.fogEnabled,
              frameIndex = frameIndex,
              fellBack = fellBack,
              actorId = record.actorId,
              spriteId = record.spriteId,
            },
          }
          actorSlots[partIndex] = slot
          slot.item.renderRevision = revision
        elseif slot.template ~= template then
          local x, y, z = computePlacement(
            record,
            entry.visual,
            geometry,
            templates.facingOffsets,
            gestureOffsetX,
            gestureOffsetY,
            gestureOffsetZ,
            isReflection
          )
          local item = slot.item
          item.billboardBase = nil
          item.center = nil
          if isStatic then
            item.billboardCenter = nil
            item.billboardScale = nil
          else
            item.transform = nil
          end
          writeFullItem(
            item,
            record,
            template,
            residentMaterial,
            geometry,
            frameIndex,
            fellBack,
            x,
            y,
            z,
            options,
            isStatic,
            isReflection
          )
          slot.template = template
          slot.renderRevision = slot.renderRevision + 1
          item.renderRevision = slot.renderRevision
          slot.last = {
            x = x,
            y = y,
            z = z,
            recordScale = checkScale(record.presentationScale),
            reflectionScaleX = checkReflectionScale(isReflection, record),
            fade = checkFade(record.presentationPaletteFade),
            fog = item.fogEnabled,
            frameIndex = frameIndex,
            fellBack = fellBack,
            actorId = record.actorId,
            spriteId = record.spriteId,
          }
        else
          local x, y, z = computePlacement(
            record,
            entry.visual,
            geometry,
            templates.facingOffsets,
            gestureOffsetX,
            gestureOffsetY,
            gestureOffsetZ,
            isReflection
          )
          local recordScale = checkScale(record.presentationScale)
          local reflectionScaleX = checkReflectionScale(isReflection, record)
          local fade = checkFade(record.presentationPaletteFade)
          local fogOverride = nil
          if options ~= nil and options.fogEnabled ~= nil then
            fogOverride = options.fogEnabled
          end
          local last = slot.last
          local changed = false
          if
            x ~= last.x
            or y ~= last.y
            or z ~= last.z
            or recordScale ~= last.recordScale
            or reflectionScaleX ~= last.reflectionScaleX
            or fade ~= last.fade
            or frameIndex ~= last.frameIndex
            or fellBack ~= last.fellBack
            or record.actorId ~= last.actorId
            or record.spriteId ~= last.spriteId
          then
            changed = true
          else
            local resolvedFog
            if fogOverride ~= nil then
              resolvedFog = resolveFog(fogOverride, template.polygon.fogEnabled)
            else
              resolvedFog = template.polygon.fogEnabled
            end
            if resolvedFog ~= last.fog then
              changed = true
            end
          end
          if changed then
            local item = slot.item
            local fogEnabled = resolveFog(fogOverride, template.polygon.fogEnabled)
            if isStatic then
              writeTranslation(item.transform, x, y, z)
            else
              local billboardBase = writeBillboardBase(item, x, y, z, geometry.baseTransform)
              local billboardCenter = item.billboardCenter or {}
              billboardCenter[1] = billboardBase[13]
              billboardCenter[2] = billboardBase[14]
              billboardCenter[3] = billboardBase[15]
              item.billboardCenter = billboardCenter
              local baseScale = template.baseScale
              local itemScale = item.billboardScale
              if type(itemScale) ~= "table" or itemScale == baseScale then
                itemScale = {}
                item.billboardScale = itemScale
              end
              itemScale[1] = baseScale[1] * recordScale * reflectionScaleX
              itemScale[2] = baseScale[2] * recordScale
              itemScale[3] = baseScale[3] * recordScale
            end
            item.material.paletteFadeAmount = fade
            item.fogEnabled = fogEnabled
            item.actorId = record.actorId
            item.spriteId = record.spriteId
            item.frameIndex = frameIndex
            item.poseFellBack = fellBack
            slot.renderRevision = slot.renderRevision + 1
            item.renderRevision = slot.renderRevision
            slot.last = {
              x = x,
              y = y,
              z = z,
              recordScale = recordScale,
              reflectionScaleX = reflectionScaleX,
              fade = fade,
              fog = fogEnabled,
              frameIndex = frameIndex,
              fellBack = fellBack,
              actorId = record.actorId,
              spriteId = record.spriteId,
            }
          end
        end
        itemCount = itemCount + 1
        items[itemCount] = slot.item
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
