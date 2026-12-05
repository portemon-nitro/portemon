-- NitroPoseBackend: the pose evaluator for models whose source is a Nitro
-- NSBMD (the "Nitro backend" of the pose contract). The effective transform
-- of a Nitro model comes from replaying its SBC draw stream -- NODEDESC
-- joint matrices, POSSCALE, MTX slot restores, NODEMIX, billboards -- over
-- the animated joint results, so the runtime cannot evaluate it from the
-- neutral IR alone; the digest side compiles that stream into the model's
-- transform program (NsbmdTransformProgram) and this backend executes it
-- with the pose provider built from the instance's joint attachments.
--
-- Sampling the attachments runs through CompiledNsbcaSampler over the
-- clips' compiled payloads (NsbcaClipCompiler, digest side) -- the runtime
-- never touches NSBCA bytes -- then the sampled results compose directly
-- into SRT records via NitroJointState before SBC replay, the same steps
-- the digest-side NsbcaPoseProvider follows over raw decodes. Attachments
-- apply in array order: a later attachment overwrites the node tracks it
-- shares with an earlier one, and disjoint tracks apply independently.
--
-- The output is the PoseState: per-node matrices and visibility plus
-- per-mesh draw transforms -- a Nitro draw is not one node matrix, so every
-- dynamic mesh carries the matrix its transform source resolves to. A mesh
-- whose compiled provenance records straddling vertices (a primitive whose
-- vertices were submitted under different matrices) also carries one bend
-- matrix per leading vertex, the transform that moves the vertex from the
-- mesh's own matrix to the matrix it was submitted under.
--
-- Geometry is compiled once; only these matrices change per frame. Pure
-- domain module.

---@class PoseState
---@field nodeMatrices { [integer]: number[] } -- [nodeIndex] = world matrix (model space)
---@field nodeVisible { [integer]: boolean } -- absent means visible
---@field drawMatrices { [string]: PoseDrawMatrix } -- per mesh id
---@field matrixSlots { [integer]: number[] } -- the matrix-stack slots as of
--  the end of the replay, tile space (engine units)

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local ErrorCodes = require("libs.assets.src.ErrorCodes")
local AnimationClip = require("libs.assets.src.model.AnimationClip")
local NitroJointState = require("libs.nds.src.nitro.g3d.NitroJointState")
local CompiledNsbcaSampler = require("libs.nds.src.nitro.g3d.CompiledNsbcaSampler")
local NsbmdSbcEvaluator = require("libs.assets.src.model.NsbmdSbcEvaluator")
local PoseContract = require("libs.assets.src.model.PoseContract")
local Matrix4 = require("libs.math.src.Matrix4")

local NitroPoseBackend = {}

---@class NitroPoseBackend.Scratch
---@field program table<string, unknown> -- the compiled transform program this scratch is sized from
---@field tileScale number
---@field sbc NsbmdSbcEvaluator.Scratch -- evaluator-owned replay storage
---@field pose PoseState -- the live pose, aliasing only scratch-owned tables
---@field provider NsbmdSbcEvaluator.PoseProvider -- stable provider reading the current sample table
---@field _srt table<integer, table<string, unknown>> -- the current sampled node records
---@field _nodePool table<integer, number[]> -- retained node-matrix tables
---@field _slotPool table<integer, number[]> -- retained matrix-slot tables
---@field _bases table<string, number[]> -- retained billboard-base tables by mesh id
---@field _inverse number[] -- scratch inverse of the current mesh's position matrix
---@field _source number[] -- scratch pre-boundary matrix of the current leading vertex
---@field _nodeByMesh table<string, integer> -- mesh id to node index, fixed by the definition
---@field _jointAttachments table<integer, unknown> -- reusable joint attachment list
---@field _jointSampler table<string, unknown> -- reusable compiled-sampler storage
---@field _srtScratch table<integer, table<string, unknown>> -- per-node SRT composition storage

-- Convert a draw matrix to engine units into an existing 16-number table:
-- only the translation column divides by the tile size (the uniform model-to-tile scale).
---@param out number[]
---@param m number[]
---@param tileScale number
---@return number[]
local function toTilesInto(out, m, tileScale)
  for i = 1, 12 do
    out[i] = m[i]
  end
  out[13], out[14], out[15] = m[13] * tileScale, m[14] * tileScale, m[15] * tileScale
  out[16] = m[16]
  return out
end

-- The linear part of a 4x4 into an existing 16-number table (translation
-- zeroed): the matrix a direction vector transforms by.
---@param out number[]
---@param m number[]
---@return number[]
local function linearInto(out, m)
  out[1], out[2], out[3], out[4] = m[1], m[2], m[3], 0
  out[5], out[6], out[7], out[8] = m[5], m[6], m[7], 0
  out[9], out[10], out[11], out[12] = m[9], m[10], m[11], 0
  out[13], out[14], out[15], out[16] = 0, 0, 0, 1
  return out
end

---@param pool table<integer, number[]>
---@param live table<integer, number[]>
---@param key integer
---@return number[]
local function reusablePooled(pool, live, key)
  local m = pool[key]
  if not m then
    m = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
    pool[key] = m
  end
  live[key] = m
  return m
end

-- The effective per-node SRT records from the instance's joint attachments:
-- sampling per node, with channels the clips leave to the model resolved
-- against the program's bind SRTs. Attachments apply in array order into
-- `out`, so a later attachment overwrites the node tracks it shares with
-- an earlier one (last wins) while disjoint tracks apply independently;
-- the sampled results feed SRT composition directly instead of another
-- single-contributor blend copy.
---@param program table<string, unknown>
---@param attachments table<integer, unknown>
---@param out table<integer, table<string, unknown>>
---@param jointSampler table<string, unknown>
---@param srtScratch table<integer, table<string, unknown>>
---@return table<integer, table<string, unknown>>
local function nodeSrt(program, attachments, out, jointSampler, srtScratch)
  for key in pairs(out) do
    out[key] = nil
  end
  for _, attachment in ipairs(attachments) do
    local clip = attachment.clip
    if not clip.compiled then
      Errors.raise(
        FieldErrors.POSE_NITRO_JOINT_CLIP_NOT_COMPILED,
        "joint clip "
          .. clip.id
          .. " on model "
          .. program.name
          .. " is not a compiled NSBCA clip; the Nitro backend cannot sample it",
        { clip = clip.id, model = program.name }
      )
    end
    for _, track in ipairs(clip.tracks) do
      local nodeIndex = attachment.binding.map[track.target]
      -- Targets that name nodes the program does not carry are ignored,
      -- like the digest-side provider's permissive binding.
      if nodeIndex ~= nil and program.nodes[nodeIndex + 1] then
        local result = CompiledNsbcaSampler.sampleInto(jointSampler, clip, track.targetIndex, attachment.player.frameFx)
        local nodeScratch = srtScratch[nodeIndex]
        if nodeScratch == nil then
          nodeScratch = NitroJointState.newScratch()
          srtScratch[nodeIndex] = nodeScratch
        end
        out[nodeIndex] = NitroJointState.srtFromBlendInto(nodeScratch, result, program.nodes[nodeIndex + 1])
      end
    end
  end
  return out
end

-- The identity matrix shared as a read-only conversion source (never mutated).
local IDENTITY_MATRIX = Matrix4.identity()

-- Resolve one mesh's position matrix against its draw record into `out`. A nil source
-- (baked billboard segments) resolves to identity; a source naming a
-- matrix-stack slot the draw's restore-stack snapshot does not hold is a
-- broken compiled transform program and raises (drawing identity instead
-- would silently misplace the geometry).
---@param draw SbcDraw
---@param source DrawSource|nil
---@param tileScale number
---@param modelKey string
---@param out number[]
---@return number[] -- 16-element column-major matrix, engine units
local function resolvePositionInto(draw, source, tileScale, modelKey, out)
  if source == PoseContract.DRAW then
    return toTilesInto(out, draw.matrix, tileScale)
  end
  if source == nil then
    return toTilesInto(out, IDENTITY_MATRIX, tileScale)
  end
  local slot = draw.restoreStack[source.slot]
  if not slot then
    Errors.raise(
      ErrorCodes.POSE_NITRO_SLOT_NOT_FOUND,
      "mesh transform source names matrix-stack slot " .. tostring(source.slot) .. " the draw does not hold",
      { slot = source.slot, model = modelKey }
    )
  end
  return toTilesInto(out, slot, tileScale)
end

-- The affine inverse of `m` (linear part plus translation) into `out`.
-- Returns false, leaving `out` unspecified, when the linear part is singular.
---@param out number[]
---@param m number[]
---@return boolean
local function invertAffineInto(out, m)
  local a, b, c = m[1], m[5], m[9]
  local d, e, f = m[2], m[6], m[10]
  local g, h, i = m[3], m[7], m[11]
  local det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
  if math.abs(det) < 1e-12 then
    return false
  end
  out[1], out[2], out[3], out[4] = (e * i - f * h) / det, -(d * i - f * g) / det, (d * h - e * g) / det, 0
  out[5], out[6], out[7], out[8] = -(b * i - c * h) / det, (a * i - c * g) / det, -(a * h - b * g) / det, 0
  out[9], out[10], out[11], out[12] = (b * f - c * e) / det, -(a * f - c * d) / det, (a * e - b * d) / det, 0
  local tx, ty, tz = m[13], m[14], m[15]
  out[13] = -(out[1] * tx + out[5] * ty + out[9] * tz)
  out[14] = -(out[2] * tx + out[6] * ty + out[10] * tz)
  out[15] = -(out[3] * tx + out[7] * ty + out[11] * tz)
  out[16] = 1
  return true
end

-- out = a * b for affine column-major 4x4 tables (bottom row 0,0,0,1).
---@param out number[]
---@param a number[]
---@param b number[]
local function multiplyAffineInto(out, a, b)
  for col = 0, 3 do
    local bx, by, bz = b[col * 4 + 1], b[col * 4 + 2], b[col * 4 + 3]
    out[col * 4 + 1] = a[1] * bx + a[5] * by + a[9] * bz
    out[col * 4 + 2] = a[2] * bx + a[6] * by + a[10] * bz
    out[col * 4 + 3] = a[3] * bx + a[7] * by + a[11] * bz
    out[col * 4 + 4] = 0
  end
  out[13] = out[13] + a[13]
  out[14] = out[14] + a[14]
  out[15] = out[15] + a[15]
  out[16] = 1
end

-- The bend of each leading vertex of a straddling mesh into `straddle.bends`:
-- M_position^-1 * M_source_i. The mesh's geometry is drawn under its own
-- position matrix, so applying the bend first places the vertex exactly where
-- its pre-boundary matrix put it. A singular position matrix collapses the
-- whole segment to a plane, so there is nothing to bend and the bends stay
-- identity.
---@param straddle PoseDrawMatrix.Straddle
---@param sources DrawSource[]
---@param draw SbcDraw
---@param position number[]
---@param tileScale number
---@param modelKey string
---@param scratch NitroPoseBackend.Scratch
local function resolveBendsInto(straddle, sources, draw, position, tileScale, modelKey, scratch)
  local invertible = invertAffineInto(scratch._inverse, position)
  for i, source in ipairs(sources) do
    local bend = straddle.bends[i]
    resolvePositionInto(draw, source, tileScale, modelKey, scratch._source)
    if invertible then
      multiplyAffineInto(bend, scratch._inverse, scratch._source)
    else
      toTilesInto(bend, IDENTITY_MATRIX, 1)
    end
  end
end

-- The definition's program, or raise the missing-program diagnostic.
---@param definition table<string, unknown>
---@return table<string, unknown>
local function requireProgram(definition)
  local backend = definition.backend
  if not backend or not backend.program then
    Errors.raise(
      FieldErrors.POSE_NITRO_NO_TRANSFORM_PROGRAM,
      "model " .. definition.key .. " has no compiled transform program in its backend payload",
      { modelKey = definition.key }
    )
  end
  return backend.program
end

-- A mesh's retained draw record. Straddling meshes own their bend matrices.
---@param mesh table<string, unknown>
---@return PoseDrawMatrix
local function newDrawRecord(mesh)
  local record = {
    position = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 },
    direction = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 },
    transformMode = mesh.transformMode,
    baseTransform = nil,
  }
  local provenance = mesh.straddle
  if provenance then
    assert(mesh.positionSource ~= nil, "a straddling mesh resolves under a position source")
    local bends = {}
    for i = 1, #provenance.sources do
      bends[i] = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
    end
    record.straddle = { count = #provenance.sources, bends = bends }
  end
  return record
end

-- Owner-held reusable pose storage for one model definition: compiled-
-- sampler scratch, per-node SRT composition scratch, and pose/draw/node/
-- slot/billboard containers stay retained for reuse across evaluations.
-- SBC replay keeps its own evaluator-owned storage.
---@param definition table<string, unknown>
---@return NitroPoseBackend.Scratch
function NitroPoseBackend.newScratch(definition)
  assert(
    type(definition) == "table" and definition.key ~= nil,
    "NitroPoseBackend.newScratch requires a model definition"
  )
  local program = requireProgram(definition)
  local backend = definition.backend
  local scratch = {
    program = program,
    tileScale = program.tileScale,
    sbc = NsbmdSbcEvaluator.newScratch(program),
    pose = {
      nodeMatrices = {},
      nodeVisible = {},
      drawMatrices = {},
      matrixSlots = {},
    },
    provider = {},
    _srt = {},
    _nodePool = {},
    _slotPool = {},
    _bases = {},
    _inverse = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 },
    _source = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 },
    _nodeByMesh = {},
    _jointAttachments = {},
    _jointSampler = CompiledNsbcaSampler.newScratch(),
    _srtScratch = {},
  }
  local function nodeSRT(nodeIndex)
    return scratch._srt[nodeIndex]
  end
  scratch.provider = {
    nodeSRT = nodeSRT,
  }
  -- Pre-size per-node SRT composition storage from the program topology so
  -- a previously unaffected node does not allocate when it first receives
  -- the already-known clip topology.
  for nodeIndex in ipairs(program.nodes or {}) do
    scratch._srtScratch[nodeIndex - 1] = NitroJointState.newScratch()
  end
  for _, mesh in ipairs(definition.meshes or {}) do
    scratch._nodeByMesh[mesh.id] = mesh.nodeIndex
  end
  for meshId, mesh in pairs(backend.meshes or {}) do
    scratch.pose.drawMatrices[meshId] = newDrawRecord(mesh)
  end
  return scratch
end

-- Evaluate `instance` into its scratch-owned live pose. Joint attachments
-- drive the program in attach order: a later attachment overwrites the
-- node tracks it shares with an earlier one, and disjoint tracks apply
-- independently. Material attachments do not affect the pose. Every
-- optional field is overwritten or cleared each evaluation, so no previous
-- frame contribution survives an animation stopping. Returns the same pose
-- containers on every call while the mesh set is unchanged.
---@param instance table<string, unknown>
---@param scratch NitroPoseBackend.Scratch
---@return PoseState
function NitroPoseBackend.evaluateInto(instance, scratch)
  local def = instance.definition
  local program = requireProgram(def)
  local tileScale = program.tileScale

  local jointAttachments =
    instance.animationState:attachmentsInto(AnimationClip.CATEGORIES.joint, scratch._jointAttachments)
  nodeSrt(program, jointAttachments, scratch._srt, scratch._jointSampler, scratch._srtScratch)
  local result = NsbmdSbcEvaluator.evaluateInto(program, scratch.provider, scratch.sbc)

  local pose = scratch.pose
  for key in pairs(pose.nodeVisible) do
    pose.nodeVisible[key] = nil
  end
  for nodeIndex, visible in pairs(result.nodeVisibility) do
    if visible == false then
      pose.nodeVisible[nodeIndex] = false
    end
  end

  for key in pairs(pose.nodeMatrices) do
    pose.nodeMatrices[key] = nil
  end
  for nodeIndex, m in pairs(result.nodeMatrices) do
    local cell = reusablePooled(scratch._nodePool, pose.nodeMatrices, nodeIndex)
    for i = 1, 16 do
      cell[i] = m[i]
    end
  end

  local backend = def.backend
  local nodeByMesh = scratch._nodeByMesh
  for meshId, mesh in pairs(backend.meshes or {}) do
    local draw = result.draws[mesh.drawIndex + 1]
    if not draw then
      -- A mesh whose node is hidden this frame has no draw in the filtered
      -- list even though the program produces it: it carries an identity
      -- placeholder the draw path skips over (hidden meshes are never
      -- drawn). A missing draw on a visible node is a broken compiled
      -- program and still raises.
      if result.nodeVisibility[nodeByMesh[meshId]] ~= false then
        Errors.raise(
          FieldErrors.POSE_NITRO_DRAW_MISSING,
          "dynamic mesh "
            .. meshId
            .. " references draw "
            .. tostring(mesh.drawIndex)
            .. " which the program does not produce",
          { meshId = meshId, drawIndex = mesh.drawIndex, model = def.key }
        )
      end
    end
    local record = pose.drawMatrices[meshId]
    if not record then
      record = newDrawRecord(mesh)
      pose.drawMatrices[meshId] = record
    end
    if draw then
      resolvePositionInto(draw, mesh.positionSource, tileScale, def.key, record.position)
      linearInto(record.direction, record.position)
      if mesh.straddle then
        resolveBendsInto(
          assert(record.straddle),
          mesh.straddle.sources,
          draw,
          record.position,
          tileScale,
          def.key,
          scratch
        )
      end
    else
      toTilesInto(record.position, IDENTITY_MATRIX, tileScale)
      linearInto(record.direction, record.position)
    end
    record.transformMode = mesh.transformMode
    if record.transformMode == PoseContract.BILLBOARD then
      if draw then
        local base = scratch._bases[meshId]
        if not base then
          base = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
          scratch._bases[meshId] = base
        end
        record.baseTransform =
          toTilesInto(base, assert(draw.baseTransform, "billboard draw carries no captured base transform"), tileScale)
      else
        record.baseTransform = nil
      end
    else
      record.baseTransform = nil
    end
  end

  for key in pairs(pose.matrixSlots) do
    pose.matrixSlots[key] = nil
  end
  for slot, m in pairs(result.matrixSlots or {}) do
    toTilesInto(reusablePooled(scratch._slotPool, pose.matrixSlots, slot), m, tileScale)
  end

  return pose
end

-- Copy one 16-number matrix into a fresh independent table.
---@param m number[]
---@return number[]
local function snapshotMatrix(m)
  local out = {}
  for i = 1, 16 do
    out[i] = m[i]
  end
  return out
end

-- Copy one 16-number matrix into existing storage, returning it.
---@param out number[]
---@param m number[]
---@return number[]
local function copyMatrixInto(out, m)
  for i = 1, 16 do
    out[i] = m[i]
  end
  return out
end

-- An independent PoseState snapshot of a live pose: later evaluations never
-- mutate it. The snapshot carries only CPU numbers (no scratch aliases),
-- so it can be retained and restored without pinning instance storage.
---@param live PoseState
---@return PoseState
local function snapshotPose(live)
  local nodeVisible = {}
  for nodeIndex, visible in pairs(live.nodeVisible) do
    nodeVisible[nodeIndex] = visible
  end
  local nodeMatrices = {}
  for nodeIndex, m in pairs(live.nodeMatrices) do
    nodeMatrices[nodeIndex] = snapshotMatrix(m)
  end
  local drawMatrices = {}
  for meshId, record in pairs(live.drawMatrices) do
    local straddle
    if record.straddle then
      local bends = {}
      for i = 1, record.straddle.count do
        bends[i] = snapshotMatrix(record.straddle.bends[i])
      end
      straddle = { count = record.straddle.count, bends = bends }
    end
    drawMatrices[meshId] = {
      position = snapshotMatrix(record.position),
      direction = snapshotMatrix(record.direction),
      transformMode = record.transformMode,
      baseTransform = record.baseTransform and snapshotMatrix(record.baseTransform) or nil,
      straddle = straddle,
    }
  end
  local matrixSlots = {}
  for slot, m in pairs(live.matrixSlots) do
    matrixSlots[slot] = snapshotMatrix(m)
  end
  return {
    nodeMatrices = nodeMatrices,
    nodeVisible = nodeVisible,
    drawMatrices = drawMatrices,
    matrixSlots = matrixSlots,
  }
end

-- Evaluate `instance` into an independent PoseState snapshot: later
-- evaluations never mutate it. See evaluateInto for the reused-storage path.
-- The definition is nitro by construction (there is no sourceBackend abstraction;
-- this backend IS the direct pose path).
---@param instance table<string, unknown>
---@return PoseState
function NitroPoseBackend.evaluate(instance)
  local scratch = NitroPoseBackend.newScratch(instance.definition)
  local live = NitroPoseBackend.evaluateInto(instance, scratch)
  return snapshotPose(live)
end

-- A detached snapshot of a live pose, independent of every scratch pool.
-- ModelInstance retains these for eligible phases; restoreInto puts one back.
---@param live PoseState
---@return PoseState
function NitroPoseBackend.snapshot(live)
  return snapshotPose(live)
end

-- Restore a snapshot into existing scratch-owned pose storage: every live
-- container is overwritten or cleared, so no previous frame contribution
-- survives. The snapshot itself is only read, never aliased, and stays
-- immutable and shareable. Draw records the snapshot does not carry reset
-- to the identity placeholder.
---@param scratch NitroPoseBackend.Scratch
---@param snapshot PoseState
---@return PoseState
function NitroPoseBackend.restoreInto(scratch, snapshot)
  local pose = scratch.pose
  for key in pairs(pose.nodeVisible) do
    pose.nodeVisible[key] = nil
  end
  for nodeIndex, visible in pairs(snapshot.nodeVisible) do
    pose.nodeVisible[nodeIndex] = visible
  end
  for key in pairs(pose.nodeMatrices) do
    pose.nodeMatrices[key] = nil
  end
  for nodeIndex, m in pairs(snapshot.nodeMatrices) do
    copyMatrixInto(reusablePooled(scratch._nodePool, pose.nodeMatrices, nodeIndex), m)
  end
  for meshId, record in pairs(pose.drawMatrices) do
    local saved = snapshot.drawMatrices[meshId]
    if saved then
      copyMatrixInto(record.position, saved.position)
      copyMatrixInto(record.direction, saved.direction)
      record.transformMode = saved.transformMode
      if saved.baseTransform then
        local base = scratch._bases[meshId]
        if not base then
          base = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
          scratch._bases[meshId] = base
        end
        record.baseTransform = copyMatrixInto(base, saved.baseTransform)
      else
        record.baseTransform = nil
      end
      if saved.straddle then
        local live = record.straddle
        if not live or live.count ~= saved.straddle.count then
          local bends = {}
          for i = 1, saved.straddle.count do
            bends[i] = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
          end
          live = { count = saved.straddle.count, bends = bends }
          record.straddle = live
        end
        for i = 1, saved.straddle.count do
          copyMatrixInto(live.bends[i], saved.straddle.bends[i])
        end
      else
        record.straddle = nil
      end
    else
      toTilesInto(record.position, IDENTITY_MATRIX, scratch.tileScale)
      linearInto(record.direction, record.position)
      record.baseTransform = nil
      record.straddle = nil
    end
  end
  for key in pairs(pose.matrixSlots) do
    pose.matrixSlots[key] = nil
  end
  for slot, m in pairs(snapshot.matrixSlots) do
    copyMatrixInto(reusablePooled(scratch._slotPool, pose.matrixSlots, slot), m)
  end
  return pose
end

return NitroPoseBackend
