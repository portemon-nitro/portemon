-- ModelInstance: the per-model runtime object above the pose backend. An
-- instance owns the placement transform, the animation state
-- (ModelAnimationState), the per-instance material state, and the last
-- evaluated pose; it is the only animation-facing API gameplay touches.
-- Nothing here knows NSBCA, NARC, SBC, matrix slots, or Nitro animation
-- resource indices -- those live in the compiled transform program behind
-- NitroPoseBackend.
--
-- Usage per frame: instance:updateFixed() advances every attachment player,
-- instance:evaluatePose() recomputes the pose state through the nitro
-- backend, then drawItems(renderMeshesById) produces draw items in the
-- production renderer's shape (the same item contract the field renderer consumes
-- for map/building draws). drawItems also re-evaluates the effective material
-- state from the material attachments -- UV transforms, pattern variants,
-- animated colors, and the recomputed render classification -- so the item
-- contract always reflects the current frame. `renderMeshesById` supplies
-- the built mesh per mesh id (the caller builds love meshes from the
-- definition's referenced .g4mesh geometry); drawItems itself stays pure so
-- pose and item math are testable without graphics. An optional
-- `resolveImage` callback (opts.resolveImage) maps a texture key to the
-- caller's sampling handle (image + palette + indexed) or a bare image
-- object; without one items draw untextured.
--
-- The definition and its clips are immutable and shared; materialState is
-- the instance's own map, so two instances of one model can animate at
-- different frames and with different material overrides. Pure domain module.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FixedPoint = require("libs.math.src.FixedPoint")
local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local ModelAnimationState = require("libs.hgss.src.presentation.ModelAnimationState")
local AnimationPlayer = require("libs.hgss.src.presentation.AnimationPlayer")
local NitroPoseBackend = require("libs.hgss.src.presentation.NitroPoseBackend")
local PoseContract = require("libs.assets.src.model.PoseContract")
local MaterialEvaluator = require("libs.hgss.src.presentation.MaterialEvaluator")
local AlphaClassifier = require("libs.nds.src.gx.AlphaClassifier")
local PolygonState = require("libs.assets.src.model.PolygonState")
local AnimationClip = require("libs.assets.src.model.AnimationClip")
local BillboardTransform = require("libs.hgss.src.presentation.BillboardTransform")

-- Material color channels in evaluation order.
local COLOR_CHANNELS = { "diffuse", "ambient", "specular", "emission" }
-- Frame channels a material sample may bind.
local FRAME_CHANNELS = { "patF", "srtF", "colF" }

---@class MaterialRGB
---@field r integer
---@field g integer
---@field b integer

---@class MaterialInstanceState
---@field texture string|nil
---@field texWidth integer|nil
---@field texHeight integer|nil
---@field colors MaterialColorComponents
---@field colorAnimated boolean -- a playing NSBMA clip drives the colors
---@field polygonAlpha integer
---@field texMatrix number[]
---@field alphaClass string|nil

---@class ModelInstance.Material : MaterialEvaluator.Material
---@field id integer
---@field alphaMode string

---@class ModelInstance.EffectiveMaterial
---@field image unknown|nil bound source image of the evaluated material
---@field palette unknown|nil exact RGBA palette when the material samples indexed
---@field indexed boolean? true when the material samples through its palette
---@field texMatrix number[]
---@field matDiffuse number[]
---@field matAmbient number[]
---@field matSpecular number[]
---@field matEmission number[]
---@field colorsAnimated boolean
---@field alphaClass string
---@field polygonAlpha number

---@class ModelInstance.DrawSlot
---@field item ModelDrawItem
---@field transformBuffer Matrix4.Buffer
---@field _center number[]
---@field _scale number[]
---@field verified boolean true once the slot's assembled draw mapping passed its first-draw check
---@field _poseV integer? content revision of the pose the slot last assembled
---@field _xformV integer? content revision of the instance transform the slot last assembled
---@field _matV integer? content revision of the slot's material the slot last assembled
---@field _meshHandle unknown|nil render mesh handle the slot last assembled
---@field _meshState table<string, unknown>|nil backend mesh record the slot last assembled
---@field _meshCenter number[]|nil model-space center the slot last assembled
---@field _meshBounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }|nil cached model-space bounds the slot last assembled

---@class ModelInstance
---@field definition table<string, unknown>
---@field transform number[]
---@field animationState table<string, unknown>
---@field materialState { [integer]: MaterialInstanceState }
---@field poseState PoseState|nil
---@field renderMeshesById table<string, unknown>|nil -- caller-built render meshes per mesh id
---@field resolveImage fun(key: string, materialId: integer): table<string, unknown>|unknown|nil sampling handle or bare image
---@field timeOfDayPlan table<string, unknown>|nil -- band plan the scene loader attaches (TimeOfDayProps.plan)
---@field _poseScratch table<string, unknown>|nil -- backend-owned reusable pose storage, built on first evaluation
---@field _drawItems ModelDrawItem[] -- the live draw list, reused across evaluations
---@field _slots ModelInstance.DrawSlot[] -- one stable record slot per definition mesh
---@field _materials table<integer, ModelInstance.EffectiveMaterial> -- one stable material record per material index
---@field _instanceBuffer Matrix4.Buffer -- reusable instance-transform matrix storage
---@field _poseBuffer Matrix4.Buffer -- reusable pose-matrix matrix storage
---@field _jointSig table<string, unknown> -- remembered joint input tuple ({ n: integer, [i]: { attachment, frameFx } })
---@field _jointScratch table<integer, unknown> -- caller-owned joint attachment scratch, reused across evaluations
---@field _programSig table<string, unknown> -- remembered program routing fingerprint ({ n: integer, [i]: { field: value } })
---@field _poseVersion integer -- content revision of the retained pose, advanced per successful evaluation
---@field _materialSig table<integer, table<string, unknown>> -- remembered per-material input tuple by material index
---@field _materialProbe table<string, unknown> -- caller-owned per-material input scratch
---@field _materialVersion table<integer, integer> -- content revision per material index, advanced per successful refresh
---@field _effectiveVersion table<integer, integer> -- last baked revision per material index
---@field _materialScratch table<integer, unknown> -- caller-owned material attachment scratch, reused across evaluations
---@field _needSet table<integer, boolean> -- materials awaiting re-evaluation in the current evaluation
---@field _resolved table<integer, table<string, unknown>> -- remembered image binding per material index
---@field _transformSnapshot number[] -- last observed placement transform, compared as 16 scalars
---@field _transformVersion integer -- content revision of the placement transform
---@field play fun(self: ModelInstance, nameOrSemantic: string, opts: table<string, unknown>?): table<string, unknown>
---@field stop fun(self: ModelInstance, nameOrHandle: string|table<string, unknown>): integer
local ModelInstance = {}
ModelInstance.__index = ModelInstance

---@class ModelInstance.Options
---@field transform number[]?
---@field resolveImage? fun(key: string, materialId: integer): table<string, unknown>|unknown|nil sampling handle or bare image
---@field timeOfDayPlan table<string, unknown>|nil

-- The polygon draw fields the draw path consumes from a nitro backend mesh
-- record: the shared PolygonState schema minus polygonAlpha, which rides on
-- the effective material (it can be animated) rather than the batch record.
-- The descriptor gate guarantees the full field set on every batch, and
-- fromNitroDescriptor copies it onto the backend record, so the draw path
-- reads the fields directly -- never a default.
local DRAW_STATE_FIELDS = {}
for _, field in ipairs(PolygonState.FIELDS) do
  if field ~= "polygonAlpha" then
    DRAW_STATE_FIELDS[#DRAW_STATE_FIELDS + 1] = field
  end
end

-- alphaMode -> the renderer's render-pass class (the material contract). The
-- descriptor gate restricts alphaMode to this vocabulary, so a lookup can
-- never miss.
local ALPHA_CLASS = {
  opaque = AlphaClassifier.OPAQUE,
  mask = AlphaClassifier.CUTOUT,
  blend = AlphaClassifier.TRANSLUCENT,
}

-- Bounded definition-local sample storage shared by the pose and material
-- channels of every instance of one immutable definition. Weak keys: the
-- store disappears with the definition. Sample keys use definition-local
-- clip/binding identity plus exact source frames (and the program routing
-- fingerprint for poses); values never reference live attachments, players,
-- instances, GPU handles, or resolvers, so release is natural and no
-- reference cycle can pin rendering resources. One FIFO budget covers
-- both sample kinds: 16 entries and 16,384 numeric scalars total; a single
-- over-budget sample is evaluated live and never stored.
local SAMPLE_ENTRY_LIMIT = 16
local SAMPLE_SCALAR_LIMIT = 16384

local definitionSamples = setmetatable({}, { __mode = "k" })

---@param definition table<string, unknown>
---@return table<string, unknown>
local function sampleStore(definition)
  local store = definitionSamples[definition]
  if not store then
    store = { entries = {}, scalars = 0 }
    definitionSamples[definition] = store
  end
  return store
end

---@param store table<string, unknown>
---@param cells integer
local function evictFor(store, cells)
  while #store.entries >= SAMPLE_ENTRY_LIMIT or store.scalars + cells > SAMPLE_SCALAR_LIMIT do
    local evicted = table.remove(store.entries, 1)
    store.scalars = store.scalars - evicted.cells
  end
end

---@param store table<string, unknown>
---@param entry table<string, unknown>
local function rememberSample(store, entry)
  if entry.cells > SAMPLE_SCALAR_LIMIT then
    return
  end
  evictFor(store, entry.cells)
  store.entries[#store.entries + 1] = entry
  store.scalars = store.scalars + entry.cells
end

-- The exact joint input tuple: ordered live-attachment identity plus each
-- player's current frame. Attachment identity carries clip and binding;
-- player identity alone is insufficient because players mutate in place,
-- and completion alone is insufficient because the terminal frame differs
-- from a wrapped zero. This live identity guards only the instance's own
-- retained pose; the shared sample store below keys on definition-local
-- clip/binding/frame instead.
---@param remembered table<string, unknown> committed tuple ({ n, [i] = { attachment, frameFx } })
---@param attachments table<integer, unknown>
---@return boolean
local function jointInputsEqual(remembered, attachments)
  if remembered.n ~= #attachments then
    return false
  end
  for i, attachment in ipairs(attachments) do
    local slot = remembered[i]
    if slot.attachment ~= attachment or slot.frameFx ~= attachment.player.frameFx then
      return false
    end
  end
  return true
end

---@param remembered table<string, unknown>
---@param attachments table<integer, unknown>
local function commitJointInputs(remembered, attachments)
  remembered.n = #attachments
  for i, attachment in ipairs(attachments) do
    local slot = remembered[i]
    if not slot then
      slot = {}
      remembered[i] = slot
    end
    slot.attachment = attachment
    slot.frameFx = attachment.player.frameFx
  end
  for i = #attachments + 1, #remembered do
    remembered[i] = nil
  end
end

-- The exact program routing surface the pose replay consumes per command.
-- Commands are compiler-produced and immutable; only the NODE visibility
-- flag is ever mutated behind the instance (existing hide/show coverage
-- flips it directly), but every routing field is compared so a changed
-- program can never hit a stale pose.
local PROGRAM_COMMAND_FIELDS = {
  "opcode",
  "nodeIndex",
  "parentIndex",
  "visible",
  "matrixSlot",
  "materialIndex",
  "shapeIndex",
  "option",
  "optionBits",
  "flags",
}

---@param remembered table<string, unknown> committed fingerprints ({ n, [i] = { field = value } })
---@param commands table<integer, table<string, unknown>>?
---@return boolean
local function programInputsEqual(remembered, commands)
  if remembered == nil then
    return commands == nil or #commands == 0
  end
  local count = commands and #commands or 0
  if remembered.n ~= count then
    return false
  end
  if commands then
    for i, command in ipairs(commands) do
      local slot = remembered[i]
      for _, field in ipairs(PROGRAM_COMMAND_FIELDS) do
        if slot[field] ~= command[field] then
          return false
        end
      end
    end
  end
  return true
end

-- A pose sample is eligible only for the bind state or a single joint
-- attachment at an integral source frame (the terminal included): no
-- combinatorial joint mixtures are ever stored. Fractional seeks and
-- multi-attachment combinations evaluate live every time.
---@param attachments table<integer, unknown>
---@return boolean
local function poseCacheEligible(attachments)
  if #attachments == 0 then
    return true
  end
  if #attachments > 1 then
    return false
  end
  return attachments[1].player.frameFx % AnimationPlayer.FRAME_UNIT == 0
end

---@param store table<string, unknown>
---@param attachments table<integer, unknown>
---@param commands table<integer, table<string, unknown>>? current program commands for the sample guard
---@return PoseState?
local function findPoseSample(store, attachments, commands)
  for _, entry in ipairs(store.entries) do
    if entry.kind == "pose" and entry.program ~= nil and #entry.attachments == #attachments then
      local match = true
      for i, attachment in ipairs(attachments) do
        local key = entry.attachments[i]
        -- Definition-local clip/binding identity plus the exact source frame:
        -- independent players on two instances share samples, and live
        -- attachment tables never enter the shared store.
        if
          key.clip ~= attachment.clip
          or key.binding ~= attachment.binding
          or key.frameFx ~= attachment.player.frameFx
        then
          match = false
          break
        end
      end
      if match and not programInputsEqual(entry.program, commands) then
        match = false
      end
      if match then
        return entry.pose
      end
    end
  end
  return nil
end

---@param attachments table<integer, unknown>
---@return table<integer, table<string, unknown>>
local function copyJointKey(attachments)
  local key = {}
  for i, attachment in ipairs(attachments) do
    key[i] = { clip = attachment.clip, binding = attachment.binding, frameFx = attachment.player.frameFx }
  end
  return key
end

---@param pose PoseState
---@return integer
local function countPoseScalars(pose)
  local n = 0
  for _, _ in pairs(pose.nodeMatrices) do
    n = n + 16
  end
  for _, _ in pairs(pose.matrixSlots) do
    n = n + 16
  end
  for _, record in pairs(pose.drawMatrices) do
    n = n + 32
    if record.baseTransform then
      n = n + 16
    end
    if record.straddle then
      n = n + 16 * record.straddle.count
    end
  end
  return n
end

---@param slot table<string, unknown> destination program slot under write
---@param command table<string, unknown> source program command under copy
local function copyProgramSlot(slot, command)
  for _, field in ipairs(PROGRAM_COMMAND_FIELDS) do
    slot[field] = command[field]
  end
end

---@param remembered table<string, unknown>
---@param commands table<integer, table<string, unknown>>?
local function commitProgramInputs(remembered, commands)
  local count = commands and #commands or 0
  remembered.n = count
  if commands then
    for i, command in ipairs(commands) do
      local slot = remembered[i]
      if not slot then
        slot = {}
        remembered[i] = slot
      end
      copyProgramSlot(slot, command)
    end
  end
  for i = count + 1, #remembered do
    remembered[i] = nil
  end
end

---@param commands table<integer, table<string, unknown>>?
---@return table<string, unknown> detached program fingerprint for a sample key
local function copyProgramKey(commands)
  local key = { n = commands and #commands or 0 }
  if commands then
    for i, command in ipairs(commands) do
      local slot = {}
      copyProgramSlot(slot, command)
      key[i] = slot
    end
  end
  return key
end

-- The per-material input tuple: the immutable base record plus, per
-- material kind, the bound definition-local clip identity, track, and
-- current frame. Kinds without a bound track leave their triple nil.
---@param probe table<string, unknown> caller-owned scratch record
---@param definition table<string, unknown>
---@param materialIndex integer
---@param attachments table<integer, unknown>
local function probeMaterialSig(probe, definition, materialIndex, attachments)
  probe.base = definition.materials[materialIndex + 1]
  probe.patA, probe.patF, probe.patT = nil, nil, nil
  probe.srtA, probe.srtF, probe.srtT = nil, nil, nil
  probe.colA, probe.colF, probe.colT = nil, nil, nil
  for _, attachment in ipairs(attachments) do
    local trackIndex = attachment.binding.trackByMaterial[materialIndex]
    if trackIndex ~= nil then
      -- Definition-local clip identity (not the live attachment table): two
      -- instances playing the same clip at the same frame share samples.
      local kind = attachment.clip.kind
      local frameFx = attachment.player.frameFx
      if kind == AnimationClip.KINDS.PATTERN then
        probe.patA, probe.patF, probe.patT = attachment.clip, frameFx, trackIndex
      elseif kind == AnimationClip.KINDS.TEXSRT then
        probe.srtA, probe.srtF, probe.srtT = attachment.clip, frameFx, trackIndex
      elseif kind == AnimationClip.KINDS.COLOR then
        probe.colA, probe.colF, probe.colT = attachment.clip, frameFx, trackIndex
      end
    end
  end
end

---@param committed table<string, unknown>?
---@param probe table<string, unknown>
---@return boolean
local function materialSigEqual(committed, probe)
  return committed ~= nil
    and committed.base == probe.base
    and committed.patA == probe.patA
    and committed.patF == probe.patF
    and committed.patT == probe.patT
    and committed.srtA == probe.srtA
    and committed.srtF == probe.srtF
    and committed.srtT == probe.srtT
    and committed.colA == probe.colA
    and committed.colF == probe.colF
    and committed.colT == probe.colT
end

---@param committed table<string, unknown> caller-owned record
---@param probe table<string, unknown>
local function commitMaterialSig(committed, probe)
  committed.base = probe.base
  committed.patA, committed.patF, committed.patT = probe.patA, probe.patF, probe.patT
  committed.srtA, committed.srtF, committed.srtT = probe.srtA, probe.srtF, probe.srtT
  committed.colA, committed.colF, committed.colT = probe.colA, probe.colF, probe.colT
end

-- A material sample is eligible only for the base state or a single bound
-- channel at an integral frame; multi-channel combinations evaluate live.
---@param probe table<string, unknown>
---@return boolean
local function materialSampleEligible(probe)
  local count = 0
  -- Check named channels explicitly: `ipairs({ patF, srtF, colF })` would
  -- stop at the first nil and wrongly admit SRT-only/colour-only frames.
  for _, name in ipairs(FRAME_CHANNELS) do
    local frameFx = probe[name]
    if frameFx ~= nil then
      if frameFx % AnimationPlayer.FRAME_UNIT ~= 0 then
        return false
      end
      count = count + 1
    end
  end
  return count <= 1
end

---@param store table<string, unknown>
---@param materialIndex integer
---@param probe table<string, unknown>
---@return table<string, unknown>?
local function findMaterialSample(store, materialIndex, probe)
  for _, entry in ipairs(store.entries) do
    if entry.kind == "material" and entry.materialIndex == materialIndex then
      local key = entry.key
      if
        key.base == probe.base
        and key.patA == probe.patA
        and key.patF == probe.patF
        and key.patT == probe.patT
        and key.srtA == probe.srtA
        and key.srtF == probe.srtF
        and key.srtT == probe.srtT
        and key.colA == probe.colA
        and key.colF == probe.colF
        and key.colT == probe.colT
      then
        return entry.state
      end
    end
  end
  return nil
end

---@param probe table<string, unknown>
---@return table<string, unknown>
local function copyMaterialKey(probe)
  return {
    base = probe.base,
    patA = probe.patA,
    patF = probe.patF,
    patT = probe.patT,
    srtA = probe.srtA,
    srtF = probe.srtF,
    srtT = probe.srtT,
    colA = probe.colA,
    colF = probe.colF,
    colT = probe.colT,
  }
end

---@param color table<string, integer>?
---@return table<string, integer>
local function copyColor(color)
  if color then
    return { r = color.r, g = color.g, b = color.b }
  end
  return {}
end

-- Copy sampled CPU material values into the instance-owned entry, reusing
-- its color and matrix arrays. GPU handles never ride samples; the texture
-- key resolves through the instance resolver on refresh.
---@param entry table<string, unknown> instance-owned material state
---@param sample table<string, unknown> immutable sample state
local function copyMaterialStateInto(entry, sample)
  entry.texture = sample.texture
  entry.texWidth = sample.texWidth
  entry.texHeight = sample.texHeight
  local colors = entry.colors
  if colors == nil then
    colors = { diffuse = {}, ambient = {}, specular = {}, emission = {} }
    entry.colors = colors
  end
  for _, name in ipairs(COLOR_CHANNELS) do
    local source = sample.colors[name]
    local target = colors[name]
    target.r, target.g, target.b = source.r, source.g, source.b
  end
  entry.colorAnimated = sample.colorAnimated
  entry.polygonAlpha = sample.polygonAlpha
  local matrix = entry.texMatrix
  if matrix == nil then
    entry.texMatrix = {
      sample.texMatrix[1],
      sample.texMatrix[2],
      sample.texMatrix[3],
      sample.texMatrix[4],
      sample.texMatrix[5],
      sample.texMatrix[6],
      sample.texMatrix[7],
      sample.texMatrix[8],
      sample.texMatrix[9],
    }
  else
    for i = 1, 9 do
      matrix[i] = sample.texMatrix[i]
    end
  end
  entry.alphaClass = sample.alphaClass
end

---@param entry table<string, unknown> instance-owned material state
---@return table<string, unknown> immutable sample state
local function snapshotMaterialState(entry)
  local colors = {}
  for _, name in ipairs(COLOR_CHANNELS) do
    colors[name] = copyColor(entry.colors[name])
  end
  local matrix = entry.texMatrix or { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
  return {
    texture = entry.texture,
    texWidth = entry.texWidth,
    texHeight = entry.texHeight,
    colors = colors,
    colorAnimated = entry.colorAnimated,
    polygonAlpha = entry.polygonAlpha,
    texMatrix = { matrix[1], matrix[2], matrix[3], matrix[4], matrix[5], matrix[6], matrix[7], matrix[8], matrix[9] },
    alphaClass = entry.alphaClass,
  }
end

local function identityMatrix()
  return Matrix4.identity()
end

local IDENTITY_TEX_MATRIX = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }

-- Whether a typed model matrix carries no rotation, scale, or skew: the
-- translation-only fast path for item normals, read straight from the
-- zero-based buffer so the draw path never roundtrips through Lua.
---@param transformBuffer Matrix4.Buffer
---@return boolean
local function isTranslationOnlyBuffer(transformBuffer)
  local m = transformBuffer.m
  return m[0] == 1
    and m[1] == 0
    and m[2] == 0
    and m[4] == 0
    and m[5] == 1
    and m[6] == 0
    and m[8] == 0
    and m[9] == 0
    and m[10] == 1
end

-- Load a 16-number Lua matrix into a reusable matrix buffer. Plain element
-- copies: no allocation, so warmed evaluations convert at the boundary only.
---@param buf Matrix4.Buffer
---@param m number[]
local function loadBuffer(buf, m)
  local a = buf.m
  for i = 0, 15 do
    a[i] = m[i + 1]
  end
end

-- Overwrite a 9-number normal array with the identity normal.
---@param out number[]
local function identityNormalInto(out)
  out[1], out[2], out[3] = 1, 0, 0
  out[4], out[5], out[6] = 0, 1, 0
  out[7], out[8], out[9] = 0, 0, 1
end

-- The item normal for a composed item transform, computed in one pass
-- straight from the typed slot buffer: identity for translation-only
-- transforms and for singular (zero-scale hidden) geometry, which renders
-- nothing, so its normals are moot; otherwise the inverse-transpose model
-- normal. Broken programs still raise at their own sites.
---@param out number[]
---@param transformBuffer Matrix4.Buffer
local function writeNormalInto(out, transformBuffer)
  if isTranslationOnlyBuffer(transformBuffer) then
    identityNormalInto(out)
  elseif not Matrix3.tryModelNormalBufferInto(out, transformBuffer) then
    identityNormalInto(out)
  end
end

-- One normalized RGB triple of the effective material into an existing
-- 3-number array: the evaluated channel when present, else the base color.
---@param out number[]
---@param colors MaterialColorComponents?
---@param name string
---@param baseColor { r: integer, g: integer, b: integer }
local function writeColor(out, colors, name, baseColor)
  local channel = colors and colors[name]
  if channel then
    out[1], out[2], out[3] = channel.r / 255, channel.g / 255, channel.b / 255
  else
    out[1], out[2], out[3] = baseColor.r / 255, baseColor.g / 255, baseColor.b / 255
  end
end

-- One stable draw-record slot: the item keeps its renderer-facing arrays
-- for the life of the instance, and the slot keeps the billboard component
-- arrays the item references while billboard.
---@return ModelInstance.DrawSlot
local function newDrawSlot()
  local item = {
    mesh = nil,
    material = nil,
    transform = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 },
    modelNormal = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
    billboardBase = nil,
    billboardCenter = nil,
    billboardScale = nil,
    alphaClass = "opaque",
    polygonAlpha = 1.0,
    center = nil,
    -- The per-draw content revision: 0 before the first assembly, advanced
    -- exactly when this draw's rendered values can change.
    renderRevision = 0,
  }
  return {
    item = item,
    transformBuffer = Matrix4.newBuffer(),
    _center = { 0, 0, 0 },
    _scale = { 1, 1, 1 },
    verified = false,
    _poseV = nil,
    _matV = nil,
    _xformV = nil,
    _meshHandle = nil,
    _meshState = nil,
    _meshCenter = nil,
    _meshBounds = nil,
  }
end

---@return ModelInstance.EffectiveMaterial
local function newEffectiveMaterial()
  return {
    image = nil,
    texMatrix = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
    matDiffuse = { 1, 1, 1 },
    matAmbient = { 1, 1, 1 },
    matSpecular = { 1, 1, 1 },
    matEmission = { 1, 1, 1 },
    colorsAnimated = false,
    alphaClass = "opaque",
    polygonAlpha = 1.0,
  }
end

-- The base material state with no animation: the definition's texture and
-- the per-register base colors (MaterialEvaluator.baseColors), the static
-- SRT matrix (the evaluator builds it), and the alpha class from the
-- texture's alpha usage when the record carries texture metadata, else the
-- model contract's alphaMode. The texture matrix is a fresh per-material
-- array: the evaluator writes the composed cells into the retained entry
-- in place, so sharing one module-level table would let one material's
-- refresh overwrite every other material's matrix.
local function baseMaterialState(material)
  local state = {
    texture = material.texture,
    texWidth = material.texWidth,
    texHeight = material.texHeight,
    colors = MaterialEvaluator.baseColors(material),
    polygonAlpha = material.polygonAlpha,
    texMatrix = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
  }
  if material.textureFormat ~= nil then
    state.alphaClass =
      AlphaClassifier.classify(state.polygonAlpha, material.polygonMode, material.textureFormat, material.alphaUsage)
  else
    state.alphaClass = ALPHA_CLASS[material.alphaMode]
  end
  return state
end

---@param definition ModelDefinition
---@param opts ModelInstance.Options?
---@return ModelInstance
function ModelInstance.new(definition, opts)
  assert(type(definition) == "table" and definition.key ~= nil, "ModelInstance.new requires a ModelDefinition")
  opts = opts or {}
  local transform = opts.transform or identityMatrix()
  assert(type(transform) == "table" and #transform == 16, "instance transform must be a 16-element column-major matrix")

  local materialState = {}
  for _, material in ipairs(definition.materials) do
    ---@cast material ModelInstance.Material
    materialState[material.id] = baseMaterialState(material)
  end

  -- Stable record skeletons sized from the immutable definition: one draw
  -- slot per mesh and one effective-material record per material index.
  -- Time-varying values overwrite these records in place; visibility only
  -- changes the active draw prefix, never the capacity.
  local slots = {}
  for _ in ipairs(definition.meshes) do
    slots[#slots + 1] = newDrawSlot()
  end
  -- The draw mapping is verified once per slot on first draw: every drawn
  -- mesh of a backend-carrying definition resolves to a backend draw
  -- record and a stamped model-space center, so later frames read the
  -- mapping directly instead of re-checking it per mesh per frame.
  -- Definitions without a backend payload still construct; meshes that
  -- are never drawn keep the previous behavior of never being checked.
  -- (A constructor-time check would fail meshes no draw ever touches.)
  local materials = {}
  for materialIndex in ipairs(definition.materials) do
    materials[materialIndex - 1] = newEffectiveMaterial()
  end

  -- Channel dependency tracking: remembered joint inputs, program routing
  -- fingerprints, per-material input tuples, and content versions. Versions
  -- advance only at successful evaluation boundaries; scratch buffers are
  -- caller-owned and reused so steady-state checks allocate nothing.
  local materialVersions = {}
  local effectiveVersions = {}
  local materialSig = {}
  for materialIndex = 0, #definition.materials - 1 do
    materialVersions[materialIndex] = 0
    materialSig[materialIndex] = {}
  end
  local transformSnapshot = {}
  for i = 1, 16 do
    transformSnapshot[i] = transform[i]
  end
  return setmetatable({
    definition = definition,
    transform = transform,
    animationState = ModelAnimationState.new(definition),
    materialState = materialState,
    poseState = nil,
    resolveImage = opts.resolveImage,
    _poseScratch = nil,
    _drawItems = {},
    _slots = slots,
    _materials = materials,
    _instanceBuffer = Matrix4.newBuffer(),
    _poseBuffer = Matrix4.newBuffer(),
    _jointSig = { n = 0 },
    _jointScratch = {},
    _programSig = { n = 0 },
    _poseVersion = 0,
    _materialSig = materialSig,
    _materialProbe = {},
    _materialVersion = materialVersions,
    _effectiveVersion = effectiveVersions,
    _materialScratch = {},
    _needSet = {},
    _resolved = {},
    _transformSnapshot = transformSnapshot,
    _transformVersion = 0,
  }, ModelInstance)
end

-- Advance every attachment player by one fixed step.
function ModelInstance:updateFixed()
  self.animationState:updateFixed()
end

-- Recompute the pose state from the current animation state through the
-- definition's nitro pose backend into instance-owned reusable storage.
-- Returns the live PoseState: repeated evaluations mutate the same pose
-- containers. Raises a structured error when the backend cannot evaluate
-- (no silent fallback).
--
-- Joint and program inputs are compared exactly at this boundary: an
-- unchanged tuple returns the retained pose without backend work. Eligible
-- phases (the bind state or one joint clip at an integral frame) restore a
-- bounded immutable definition sample; anything else evaluates live and
-- retains only the current result. The remembered key is invalidated before
-- evaluation and committed only on success, so a failed refresh can never
-- be hit by a later call.
---@return PoseState
function ModelInstance:evaluatePose()
  if not self._poseScratch then
    self._poseScratch = NitroPoseBackend.newScratch(self.definition)
  end
  local attachments = self.animationState:attachmentsInto(AnimationClip.CATEGORIES.joint, self._jointScratch)
  local program = self.definition.backend and self.definition.backend.program
  local commands = program and program.commands or nil
  if
    self.poseState ~= nil
    and jointInputsEqual(self._jointSig, attachments)
    and programInputsEqual(self._programSig, commands)
  then
    return self.poseState
  end
  local eligible = poseCacheEligible(attachments)
  local store
  if eligible then
    store = sampleStore(self.definition)
    -- The stored sample carries its own program fingerprint (checked inside
    -- the lookup): a fresh instance with no remembered program still hits
    -- a shared sample evaluated under the current program.
    local snapshot = findPoseSample(store, attachments, commands)
    if snapshot ~= nil then
      self.poseState = NitroPoseBackend.restoreInto(self._poseScratch, snapshot)
      commitJointInputs(self._jointSig, attachments)
      commitProgramInputs(self._programSig, commands)
      self._poseVersion = self._poseVersion + 1
      return self.poseState
    end
  end
  self._jointSig.n = -1
  local pose = NitroPoseBackend.evaluateInto(self, self._poseScratch)
  self.poseState = pose
  commitJointInputs(self._jointSig, attachments)
  commitProgramInputs(self._programSig, commands)
  self._poseVersion = self._poseVersion + 1
  if eligible then
    local snapshot = NitroPoseBackend.snapshot(pose)
    rememberSample(store or sampleStore(self.definition), {
      kind = "pose",
      attachments = copyJointKey(attachments),
      program = copyProgramKey(commands),
      pose = snapshot,
      cells = countPoseScalars(snapshot),
    })
  end
  return self.poseState
end

-- Start playing a clip, resolved by name or semantic role (e.g.
-- "door.open"). The binding comes from the definition's precomputed record;
-- player setup happens here, once per play, never per frame. `opts` passes
-- the player and loopMode through to the attachment. There is no
-- direction option; a one-shot always plays forward from 0. Returns the LIVE
-- attachment as the handle (a plain table carrying
-- clip/binding/player) for stop() -- there is no token
-- layer. Every play attaches an independent player, so several clips of
-- different kinds can run simultaneously; a second clip of a kind that is
-- already playing raises ANIM_STATE_SAME_KIND_IN_USE. A clip that binds no
-- model element raises ANIM_STATE_ZERO_BINDING and attaches nothing.
function ModelInstance:play(nameOrSemantic, opts)
  local clip = self.definition:animation(nameOrSemantic)
  if not clip then
    Errors.raise(
      FieldErrors.ANIM_INSTANCE_UNKNOWN_ANIMATION,
      "model " .. self.definition.key .. " has no clip named " .. tostring(nameOrSemantic),
      { modelKey = self.definition.key, name = nameOrSemantic }
    )
  end
  opts = opts or {}
  if opts.loopMode then
    assert(AnimationPlayer.LOOP_MODES[opts.loopMode], "loopMode must be loop or once")
  end
  assert(opts.direction == nil, "direction is not a play option: reverse playback is cut")

  local player = opts.player or AnimationPlayer.new(clip)
  if opts.loopMode then
    player.loopMode = opts.loopMode
  end

  return self.animationState:attach(clip, { player = player })
end

-- Stop playing clips: by attachment handle (exactly that attachment), or by
-- name/semantic role (every play of the matching clip). Returns the number
-- of attachments removed.
function ModelInstance:stop(nameOrHandle)
  if type(nameOrHandle) == "table" then
    return self.animationState:detach(nameOrHandle)
  end
  local removed = 0
  local state = self.animationState
  for _, category in ipairs(ModelAnimationState.GROUPS) do
    for _, attachment in ipairs(state:attachments(category)) do
      local clip = attachment.clip
      local matchesName = clip.name == nameOrHandle or clip.id == nameOrHandle
      for _, semantic in ipairs(clip.semanticNames) do
        if semantic == nameOrHandle then
          matchesName = true
        end
      end
      if matchesName then
        state:detach(attachment)
        removed = removed + 1
      end
    end
  end
  return removed
end

-- One internal material publication path: ensure the instance-owned entry
-- exists in the full state shape, copy a sample hit into it, commit the
-- probed input tuple and advance the content revision.
---@param self table<string, unknown> instance owning the material state
---@param materialIndex integer
---@param probe table<string, unknown> probed input tuple under publication
---@param sample table<string, unknown> immutable sample state under copy
local function publishMaterialSample(self, materialIndex, probe, sample)
  local entry = self.materialState[materialIndex]
  if entry == nil then
    -- Fresh entries start in the full state shape; the sample copy below overwrites every field.
    entry = {
      texture = nil,
      texWidth = nil,
      texHeight = nil,
      colors = {
        diffuse = { r = 0, g = 0, b = 0 },
        ambient = { r = 0, g = 0, b = 0 },
        specular = { r = 0, g = 0, b = 0 },
        emission = { r = 0, g = 0, b = 0 },
      },
      colorAnimated = false,
      polygonAlpha = 0,
      texMatrix = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
      alphaClass = nil,
    }
    self.materialState[materialIndex] = entry
  end
  copyMaterialStateInto(entry, sample)
  local committed = self._materialSig[materialIndex]
  if committed == nil then
    committed = {}
    self._materialSig[materialIndex] = committed
  end
  commitMaterialSig(committed, probe)
  self._materialVersion[materialIndex] = self._materialVersion[materialIndex] + 1
end

-- Evaluate exactly the requested material set, then commit each member's
-- probed tuple, advance its revision and remember an eligible sample.
-- The same path serves a single direct refresh and the batched draw path.
---@param self table<string, unknown> instance owning the material state
---@param attachments table<integer, unknown> material attachments under evaluation
---@param needSet table<integer, boolean> material indices awaiting evaluation
local function finishMaterialNeedSet(self, attachments, needSet)
  local definition = self.definition
  ---@cast definition MaterialEvaluator.Definition
  MaterialEvaluator.evaluate(definition, attachments, self.materialState, needSet)
  local store = sampleStore(self.definition)
  local probe = self._materialProbe
  for materialIndex in pairs(needSet) do
    probeMaterialSig(probe, self.definition, materialIndex, attachments)
    local committed = self._materialSig[materialIndex]
    if committed == nil then
      committed = {}
      self._materialSig[materialIndex] = committed
    end
    commitMaterialSig(committed, probe)
    self._materialVersion[materialIndex] = self._materialVersion[materialIndex] + 1
    if materialSampleEligible(probe) then
      local state = snapshotMaterialState(self.materialState[materialIndex])
      rememberSample(store, {
        kind = "material",
        materialIndex = materialIndex,
        key = copyMaterialKey(probe),
        state = state,
        cells = 22,
      })
    end
  end
end

-- Refresh one material index against the current attachments without
-- advancing any clock: on a sample hit the retained CPU values are copied
-- in, otherwise exactly that index is re-evaluated. The remembered tuple is
-- committed only on success.
---@param materialIndex integer
function ModelInstance:refreshMaterialIndex(materialIndex)
  local attachments = self.animationState:attachmentsInto(AnimationClip.CATEGORIES.material, self._materialScratch)
  local probe = self._materialProbe
  probeMaterialSig(probe, self.definition, materialIndex, attachments)
  if materialSigEqual(self._materialSig[materialIndex], probe) then
    return
  end
  if materialSampleEligible(probe) then
    local sample = findMaterialSample(sampleStore(self.definition), materialIndex, probe)
    if sample ~= nil then
      publishMaterialSample(self, materialIndex, probe, sample)
      return
    end
  end
  local single = self._needSet
  for key in pairs(single) do
    single[key] = nil
  end
  single[materialIndex] = true
  finishMaterialNeedSet(self, attachments, single)
  for key in pairs(single) do
    single[key] = nil
  end
end

-- Recompute the effective material state from the material attachments.
-- Runs inside drawItems; call it directly to inspect the state without
-- drawing. With no attachments the evaluator still runs: the static SRT
-- matrix and the base texture's alpha classification are part of the
-- effective state. Only materials whose inputs changed are re-evaluated;
-- unchanged materials keep their retained state untouched.
function ModelInstance:evaluateMaterials()
  local attachments = self.animationState:attachmentsInto(AnimationClip.CATEGORIES.material, self._materialScratch)
  local needSet = self._needSet
  for key in pairs(needSet) do
    needSet[key] = nil
  end
  local probe = self._materialProbe
  local store = nil
  for materialIndex = 0, #self.definition.materials - 1 do
    probeMaterialSig(probe, self.definition, materialIndex, attachments)
    if not materialSigEqual(self._materialSig[materialIndex], probe) then
      local hit = false
      if materialSampleEligible(probe) then
        store = store or sampleStore(self.definition)
        local sample = findMaterialSample(store, materialIndex, probe)
        if sample ~= nil then
          publishMaterialSample(self, materialIndex, probe, sample)
          hit = true
        end
      end
      if not hit then
        needSet[materialIndex] = true
      end
    end
  end
  if next(needSet) ~= nil then
    finishMaterialNeedSet(self, attachments, needSet)
    for key in pairs(needSet) do
      needSet[key] = nil
    end
  end
end

-- Bake one material index from its current evaluated state into the stable
-- effective record. The image resolves only when the texture key or the
-- resolver identity changed; a repeat refresh reuses the bound handle and
-- clears no palette it did not set. The polygon draw state (cull mode,
-- polygon mode/id, depth flags) is per draw segment and lives on the mesh
-- records, not here. Returns true when the resolved sampling handles
-- (image/palette/indexed) changed, so callers can advance the content
-- revision even when material animation state is unchanged (a resolver swap
-- with the same texture name must not leave stale pixels in retained draws).
---@param materialIndex integer
---@return boolean samplingChanged
function ModelInstance:refreshEffectiveMaterial(materialIndex)
  local material = self.definition.materials[materialIndex + 1]
  local state = self.materialState[materialIndex]
  local record = self._materials[materialIndex]
  local oldImage, oldPalette, oldIndexed = record.image, record.palette, record.indexed
  local colors = state and state.colors
  writeColor(record.matDiffuse, colors, "diffuse", material.baseColor)
  writeColor(record.matAmbient, colors, "ambient", material.baseColor)
  writeColor(record.matSpecular, colors, "specular", material.baseColor)
  writeColor(record.matEmission, colors, "emission", material.baseColor)
  local texture = state and state.texture
  local resolver = self.resolveImage
  local remembered = self._resolved[materialIndex]
  local image, palette, indexed
  if remembered and remembered.texture == texture and remembered.resolver == resolver then
    image, palette, indexed = remembered.image, remembered.palette, remembered.indexed
  else
    local resolved
    if texture and resolver then
      resolved = resolver(texture, materialIndex)
    end
    -- The resolver answers a sampling handle (image + palette + indexed) or a
    -- bare image: handles unpack onto the record so indexed materials bind
    -- their palette, while bare images sample straight with no stale palette.
    if type(resolved) == "table" and resolved.image ~= nil then
      image, palette, indexed = resolved.image, resolved.palette, resolved.indexed
    else
      image, palette, indexed = resolved, nil, nil
    end
    if not remembered then
      remembered = {}
      self._resolved[materialIndex] = remembered
    end
    remembered.texture = texture
    remembered.resolver = resolver
    remembered.image = image
    remembered.palette = palette
    remembered.indexed = indexed
  end
  record.image = image
  record.palette = palette
  record.indexed = indexed
  local texMatrix = state and state.texMatrix or IDENTITY_TEX_MATRIX
  for i = 1, 9 do
    record.texMatrix[i] = texMatrix[i]
  end
  -- A playing NSBMA color clip replaces the field profile at the register:
  -- the renderer uses the material's colors directly when this is set, and
  -- the field profile otherwise (the HGSS field policy clears all four
  -- color ownership bits, so the stored colors alone never reach the DS).
  record.colorsAnimated = state and state.colorAnimated or false
  record.alphaClass = state and state.alphaClass or ALPHA_CLASS[material.alphaMode]
  record.polygonAlpha = state.polygonAlpha / FixedPoint.RGB5_MAX
  return record.image ~= oldImage or record.palette ~= oldPalette or record.indexed ~= oldIndexed
end

---@param self table<string, unknown> instance owning the effective records
---@param materialIndex integer
local function syncEffectiveMaterial(self, materialIndex)
  local rememberedResolver = self._resolved[materialIndex]
  local resolverChanged = rememberedResolver ~= nil and rememberedResolver.resolver ~= self.resolveImage
  if self._effectiveVersion[materialIndex] ~= self._materialVersion[materialIndex] or resolverChanged then
    local samplingChanged = self:refreshEffectiveMaterial(materialIndex)
    if samplingChanged then
      self._materialVersion[materialIndex] = self._materialVersion[materialIndex] + 1
    end
    self._effectiveVersion[materialIndex] = self._materialVersion[materialIndex]
  end
end

---@param materialIndex integer
---@return ModelInstance.EffectiveMaterial
function ModelInstance:effectiveMaterial(materialIndex)
  assert(self.definition.materials[materialIndex + 1], "material index " .. tostring(materialIndex) .. " out of range")
  assert(self._materials[materialIndex], "material index " .. tostring(materialIndex) .. " has no stable record")
  self:refreshMaterialIndex(materialIndex)
  -- Direct inspection rebakes unconditionally: callers may mutate
  -- materialState directly and expect the effective record to reflect it.
  -- The batch draw path uses the conditional sync below instead.
  local samplingChanged = self:refreshEffectiveMaterial(materialIndex)
  if samplingChanged then
    self._materialVersion[materialIndex] = self._materialVersion[materialIndex] + 1
  end
  self._effectiveVersion[materialIndex] = self._materialVersion[materialIndex]
  return self._materials[materialIndex]
end

-- A draw item in the field renderer item shape (the contract the field renderer
-- consumes for map/building draws).
---@class ModelDrawItem
---@field mesh table<string, unknown> -- built render mesh for the item's mesh id
---@field material table<string, unknown> -- effective material record
---@field transform number[] -- 16-element column-major matrix
---@field modelNormal number[] -- inverse-transpose model linear transform
---@field alphaClass string
---@field polygonAlpha number
---@field polygonMode string
---@field polygonId integer
---@field lightMask integer
---@field cullMode string
---@field translucentDepthWrite boolean
---@field depthEqual boolean
---@field center number[] -- model-space center, transformed by the render queue
---@field sortBounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }|nil
---@field billboardBase number[]|nil
---@field billboardCenter number[]|nil
---@field billboardScale number[]|nil
---@field straddle PoseDrawMatrix.Straddle|nil -- bends of the mesh's leading vertices (the pose's own storage)
---@field renderRevision integer -- per-draw content revision, advanced when this draw's rendered values can change

-- Draw items in the field renderer item shape, one per visible definition
-- mesh, with the current pose. `renderMeshesById` maps mesh id -> built
-- render mesh (love Mesh in production; any object in pure tests). A mesh
-- whose node is hidden by the current pose is omitted. Before the first pose
-- evaluation meshes render at their bind placement under the instance
-- transform.
--
-- The returned array is a live view owned by the instance: repeated calls
-- overwrite the same outer array and the same per-mesh item records, so
-- callers must use the items for immediate rendering and never retain them
-- as historical state.
--
-- Nitro-backed definitions carry per-mesh draw records in the pose
-- (PoseState.drawMatrices): a Nitro draw is not one node matrix, so those
-- records -- resolved from the transform program -- replace the node-matrix
-- path, and the polygon draw state compiled per segment (cull mode, polygon
-- mode/id, depth flags) rides on the item. A billboard draw keeps the
-- camera-independent center and scale derived from its captured base; the
-- shader supplies the view-facing axes, exactly like the static building path.
-- The remaining center is the mesh's model-space bounding-box center (stamped
-- by the loader); the
-- render queue transforms it once by the item transform.
---@param renderMeshesById table<string, unknown>
---@return ModelDrawItem[]
function ModelInstance:drawItems(renderMeshesById)
  assert(type(renderMeshesById) == "table", "drawItems requires a mesh render table")
  self:evaluateMaterials()
  -- The placement transform is compared as 16 scalars: in-place mutation
  -- and table replacement are both observed without hashing the array.
  local transformChanged = false
  for i = 1, 16 do
    if self.transform[i] ~= self._transformSnapshot[i] then
      transformChanged = true
      break
    end
  end
  if transformChanged then
    for i = 1, 16 do
      self._transformSnapshot[i] = self.transform[i]
    end
    self._transformVersion = self._transformVersion + 1
  end
  -- Effective records bake once per material whose inputs changed, never
  -- once per mesh sharing it. The input tuple is the evaluated material
  -- version plus the resolver identity: a resolver swap with an unchanged
  -- texture name still refreshes, and a changed sampling handle advances
  -- the content revision so retained draws cannot reuse stale pixels.
  -- Direct and batch consumers share the same publication boundary.
  for materialIndex = 0, #self.definition.materials - 1 do
    syncEffectiveMaterial(self, materialIndex)
  end
  local items = self._drawItems
  local activeCount = 0
  local pose = self.poseState
  local poseVersion = self._poseVersion
  local transformVersion = self._transformVersion
  local backendMeshes = self.definition.backend and self.definition.backend.meshes or {}
  loadBuffer(self._instanceBuffer, self.transform)
  for meshIndex, mesh in ipairs(self.definition.meshes) do
    if not (pose and pose.nodeVisible[mesh.nodeIndex] == false) then
      ---@type PoseDrawMatrix|nil
      local draw = pose and pose.drawMatrices and pose.drawMatrices[mesh.id]
      local slot = self._slots[meshIndex]
      if not slot.verified then
        assert(
          backendMeshes[mesh.id] ~= nil,
          "backend mesh record missing for " .. mesh.id .. " (a nitro definition must cover every mesh)"
        )
        assert(mesh.center ~= nil, "mesh " .. mesh.id .. " has no stamped model-space center")
        slot.verified = true
      end
      local item = slot.item
      local meshState = backendMeshes[mesh.id]
      local meshHandle = renderMeshesById[mesh.id]
      local matVersion = self._materialVersion[mesh.materialIndex]
      -- Split geometry from material: matrix/normal/billboard/straddle work
      -- runs only when a geometric input changed; a material-only change
      -- updates material-facing state and the revision without recomputing
      -- transforms. Pose inputs are observed through the owner boundary
      -- (`evaluatePose` advances the pose version); evaluator-owned scratch
      -- is never mutated behind this comparison.
      local geometryChanged = slot._poseV ~= poseVersion
        or slot._xformV ~= transformVersion
        or slot._meshHandle ~= meshHandle
        or slot._meshState ~= meshState
        or slot._meshCenter ~= mesh.center
        or slot._meshBounds ~= mesh.sortBounds
      local materialChanged = slot._matV ~= matVersion
      local changed = geometryChanged or materialChanged
      if geometryChanged then
        if draw then
          if draw.transformMode == PoseContract.BILLBOARD then
            loadBuffer(
              self._poseBuffer,
              assert(draw.baseTransform, "billboard draw carries no captured base transform")
            )
            Matrix4.multiplyInto(slot.transformBuffer, self._instanceBuffer, self._poseBuffer)
            Matrix4.toArrayBufferInto(item.transform, slot.transformBuffer)
            item.billboardBase = item.transform
            BillboardTransform.componentsInto(slot._center, slot._scale, item.transform)
            item.billboardCenter = slot._center
            item.billboardScale = slot._scale
            identityNormalInto(item.modelNormal)
          else
            loadBuffer(self._poseBuffer, draw.position)
            Matrix4.multiplyInto(slot.transformBuffer, self._instanceBuffer, self._poseBuffer)
            Matrix4.toArrayBufferInto(item.transform, slot.transformBuffer)
            item.billboardBase = nil
            item.billboardCenter = nil
            item.billboardScale = nil
            writeNormalInto(item.modelNormal, slot.transformBuffer)
          end
        else
          if pose and pose.nodeMatrices[mesh.nodeIndex] then
            loadBuffer(self._poseBuffer, pose.nodeMatrices[mesh.nodeIndex])
          else
            Matrix4.identityInto(self._poseBuffer)
          end
          Matrix4.multiplyInto(slot.transformBuffer, self._instanceBuffer, self._poseBuffer)
          Matrix4.toArrayBufferInto(item.transform, slot.transformBuffer)
          item.billboardBase = nil
          item.billboardCenter = nil
          item.billboardScale = nil
          writeNormalInto(item.modelNormal, slot.transformBuffer)
        end
        item.straddle = draw and draw.straddle or nil
        -- The loader stamps each mesh's model-space center from the decoded
        -- geometry; a definition mesh without one cannot be sorted. It also
        -- stamps the cached model-space AABB when it resolved one; a mesh
        -- without one falls back to its projected center in the queue.
        item.center = mesh.center
        item.sortBounds = mesh.sortBounds
        -- The shared draw-state set rides on the item from the backend record
        -- (complete by contract: the descriptor gate requires every field on
        -- every batch, and fromNitroDescriptor copies the batch records).
        for _, field in ipairs(DRAW_STATE_FIELDS) do
          item[field] = meshState[field]
        end
      end
      local material = self._materials[mesh.materialIndex]
      if geometryChanged then
        item.mesh = meshHandle
      end
      item.material = material
      item.alphaClass = material.alphaClass
      item.polygonAlpha = material.polygonAlpha
      if changed then
        slot._poseV = poseVersion
        slot._xformV = transformVersion
        slot._matV = matVersion
        slot._meshHandle = meshHandle
        slot._meshState = meshState
        slot._meshCenter = mesh.center
        slot._meshBounds = mesh.sortBounds
        item.renderRevision = item.renderRevision + 1
      end
      -- Polygon alpha zero is the animations' hidden state; the GX renderer
      -- would outline it as wireframe edges.
      if item.polygonAlpha ~= 0 then
        activeCount = activeCount + 1
        items[activeCount] = item
      end
    end
  end
  for i = activeCount + 1, #items do
    items[i] = nil
  end
  return items
end

return ModelInstance
