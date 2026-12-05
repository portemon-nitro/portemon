-- Tests for NitroPoseBackend: executing the compiled transform program with
-- the pose provider built from compiled NSBCA clips. Programs and clips are
-- hand-built plain data (no NSBMD/NSBCA bytes), so the backend is exercised
-- at the engine boundary; the digest side compiles the same shapes from
-- decoded assets (NsbmdDynamicModel / NsbcaClipCompiler) and the
-- cross-check tests keep the samplers bit-identical.

local Assert = require("tests.support.Assert")
local AnimationClip = require("libs.assets.src.model.AnimationClip")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local NitroPoseBackend = require("libs.hgss.src.presentation.NitroPoseBackend")
local CompiledNsbcaSampler = require("libs.nds.src.nitro.g3d.CompiledNsbcaSampler")
local JointAnimBlend = require("libs.nds.src.nitro.g3d.JointAnimBlend")
local NitroJointState = require("libs.nds.src.nitro.g3d.NitroJointState")
local ErrorCodes = require("libs.assets.src.ErrorCodes")

local T = {}

local EPS = 1e-9

local function identity9()
  return { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
end

-- ---- fixtures ----

local function bindNode(index, opts)
  opts = opts or {}
  return {
    index = index,
    matrixStackIndex = opts.matrixStackIndex or 0,
    translation = opts.translation or { x = 0, y = 0, z = 0 },
    rotation = opts.rotation or identity9(),
    scale = opts.scale or { x = 1, y = 1, z = 1 },
    inverseScale = opts.inverseScale,
    transZero = opts.transZero ~= false,
    rotZero = opts.rotZero ~= false,
    scaleOne = opts.scaleOne ~= false,
  }
end

local function program(nodes, commands)
  return {
    name = "test",
    scalingRule = 0,
    posScale = 1,
    invPosScale = 1,
    tileScale = 1 / 16,
    nodes = nodes,
    commands = commands,
    evpMatrices = nil,
  }
end

local function drawCommands()
  return {
    { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
    { opcode = 0x02, nodeIndex = 0, visible = true },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 0 },
    { opcode = 0x01 },
  }
end

-- A compiled clip: constant translation (160, 0, 0) in fx32 words (10,0,0
-- model units), rotation and scale from the model.
local function transConstClip()
  return {
    id = "fixture:trans",
    name = "trans",
    category = "joint",
    kind = "trs",
    frameCount = 8,
    tracks = { { target = 0, targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBCA" },
    compiled = {
      anmFlags = 0,
      rotData = {},
      pivotData = {},
      targets = {
        {
          nodeIndex = 0,
          channels = {
            trans = {
              x = { source = "constant", value = 10 * 4096 },
              y = { source = "constant", value = 0 },
              z = { source = "constant", value = 0 },
            },
            rot = { source = "model" },
            scale = {
              x = { source = "model" },
              y = { source = "model" },
              z = { source = "model" },
            },
          },
        },
      },
    },
  }
end

local function singleMeshDefinition(overrides)
  overrides = overrides or {}
  local def = ModelDefinition.new({
    key = "fixture:nitro",
    nodes = {
      {
        index = 0,
        name = "root",
        translation = { x = 0, y = 0, z = 0 },
        rotation = identity9(),
        scale = { x = 1, y = 1, z = 1 },
      },
    },
    meshes = {
      {
        id = "draw0.seg0",
        nodeIndex = 0,
        materialIndex = 0,
        geometry = "fixtures/draw0.seg0.g4mesh",
        center = { 1, 0, 1 },
      },
    },
    materials = {
      {
        id = 0,
        name = "mat0",
        baseColor = { r = 255, g = 255, b = 255, a = 255 },
        alphaMode = "opaque",
        doubleSided = false,
        polygonAlpha = 31,
        texMtxMode = 0,
        texWidth = 0,
        texHeight = 0,
      },
    },
    skins = {},
    animations = overrides.animations or { transConstClip() },
    backend = {
      program = overrides.program or program({ bindNode(0) }, drawCommands()),
      meshes = overrides.meshes or {
        ["draw0.seg0"] = {
          drawIndex = 0,
          positionSource = "draw",
          transformMode = "static",
          cullMode = "back",
          polygonMode = "modulation",
          polygonId = 0,
          lightMask = 5,
          translucentDepthWrite = false,
          depthEqual = false,
          polygonAlpha = 31,
        },
      },
    },
  })
  return def
end

local function newInstance(def)
  local instance = ModelInstance.new(def)
  return instance
end

-- ---- evaluation ----

function T.animated_translation_reaches_the_draw_matrix()
  local instance = newInstance(singleMeshDefinition())
  instance:play("trans")
  instance:updateFixed() -- frame 1
  instance:evaluatePose()
  local draw = instance.poseState.drawMatrices["draw0.seg0"]
  Assert.notNil(draw)
  Assert.equal(draw.transformMode, "static")
  -- The clip's constant translation is 10 model units; the draw matrix is
  -- in engine units (tile scale 1/16).
  Assert.equal(draw.position[13], 10 / 16)
  Assert.equal(draw.direction[1], 1)
  -- The definition's single mesh item composes the instance transform.
  local items = instance:drawItems({ ["draw0.seg0"] = {} })
  Assert.equal(items[1].transform[13], 10 / 16)
end

-- A rotation clip (pivot form, A = 1, B = 0 at key 0; A = 15/16, B = 1/16
-- at key 1) over two frames.
local function rotationClip()
  return {
    id = "fixture:rot",
    name = "rot",
    category = "joint",
    kind = "trs",
    frameCount = 3,
    tracks = { { target = 0, targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBCA" },
    compiled = {
      anmFlags = 0,
      rotData = {
        { control = 0x0024, a = 4096, b = 0 },
        { control = 0x0024, a = 3840, b = 256 },
        { control = 0x0024, a = 3584, b = 512 },
      },
      pivotData = {},
      targets = {
        {
          nodeIndex = 0,
          channels = {
            trans = {
              x = { source = "model" },
              y = { source = "model" },
              z = { source = "model" },
            },
            rot = {
              source = "curve",
              rate = 1,
              limit = 3,
              storage = "fx16",
              keys = { 0x8000, 0x8001, 0x8002 },
            },
            scale = {
              x = { source = "model" },
              y = { source = "model" },
              z = { source = "model" },
            },
          },
        },
      },
    },
  }
end

function T.pose_scrubs_with_the_player()
  local instance = newInstance(singleMeshDefinition({
    animations = { rotationClip() },
  }))
  instance:play("rot")
  instance:updateFixed() -- frame 1
  instance:evaluatePose()
  -- The pose is a live view overwritten by each evaluation, so capture the
  -- number before advancing: retaining the table would observe frame 2.
  local frame1 = instance.poseState.drawMatrices["draw0.seg0"].position[1]
  instance:updateFixed() -- frame 2
  instance:evaluatePose()
  local frame2 = instance.poseState.drawMatrices["draw0.seg0"].position[1]
  -- The rotation cells differ between the two frames (A = 15/16 vs 14/16).
  Assert.isTrue(math.abs(frame1 - frame2) > EPS, "different frames resolve different draws")
end

function T.rotation_clip_changes_the_draw_matrix()
  local instance = newInstance(singleMeshDefinition({
    animations = { rotationClip() },
  }))
  instance:play("rot")
  instance:updateFixed() -- frame 1
  instance:evaluatePose()
  local draw = instance.poseState.drawMatrices["draw0.seg0"]
  -- Frame 1: A = 15/16, B = 1/16 -> the matrix maps (1,0,0) toward z.
  Assert.isTrue(math.abs(draw.position[1] - 15 / 16) < EPS, "A in the draw matrix")
  Assert.isTrue(math.abs(draw.position[3] - 1 / 16) < EPS, "B in the draw matrix")
end

function T.from_model_channels_fall_back_to_the_bind_srt()
  local bind = bindNode(0, { translation = { x = 3, y = 0, z = 0 } })
  local instance = newInstance(singleMeshDefinition({
    program = program({ bind }, drawCommands()),
    animations = { rotationClip() }, -- trans from the model
  }))
  instance:play("rot")
  instance:updateFixed()
  instance:evaluatePose()
  local draw = instance.poseState.drawMatrices["draw0.seg0"]
  -- Bind translation (3,0,0) survives the pose (tile scale 1/16).
  Assert.equal(draw.position[13], 3 / 16)
end

function T.billboard_draws_report_the_captured_base()
  local commands = {
    { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
    { opcode = 0x02, nodeIndex = 0, visible = true },
    { opcode = 0x07, option = 0, optionBits = 0 },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 0 },
    { opcode = 0x01 },
  }
  local bind = bindNode(0, { translation = { x = 160, y = 0, z = 0 }, transZero = false })
  local instance = newInstance(singleMeshDefinition({
    program = program({ bind }, commands),
    meshes = {
      ["draw0.seg0"] = {
        drawIndex = 0,
        positionSource = nil,
        transformMode = "billboard",
        cullMode = "back",
        polygonMode = "modulation",
        polygonId = 0,
        lightMask = 5,
        translucentDepthWrite = false,
        depthEqual = false,
        polygonAlpha = 31,
      },
    },
  }))
  instance:evaluatePose()
  local draw = instance.poseState.drawMatrices["draw0.seg0"]
  Assert.equal(draw.transformMode, "billboard")
  -- The captured base is the node matrix (160,0,0) model units -> tiles.
  Assert.equal(draw.baseTransform[13], 160 / 16)
  local items = instance:drawItems({ ["draw0.seg0"] = {} })
  Assert.notNil(items[1].billboardBase)
  Assert.equal(items[1].billboardBase[13], 160 / 16)
  Assert.deepEqual(items[1].billboardCenter, { 160 / 16, 0, 0 })
  Assert.deepEqual(items[1].billboardScale, { 1, 1, 1 })
  Assert.deepEqual(items[1].modelNormal, identity9())
  local nextItems = instance:drawItems({ ["draw0.seg0"] = {} })
  Assert.equal(items[1].modelNormal, nextItems[1].modelNormal, "billboards share one identity normal")
end

function T.restore_slot_sources_resolve_from_the_draw_snapshot()
  -- Two nodes; the second draw restores slot 1 (node 1's matrix).
  local commands = {
    { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
    { opcode = 0x06, nodeIndex = 1, parentIndex = 1, flags = 0 },
    { opcode = 0x03, matrixSlot = 1 },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 0 },
    { opcode = 0x01 },
  }
  local p = program({
    bindNode(0, { matrixStackIndex = 0, translation = { x = 16, y = 0, z = 0 }, transZero = false }),
    bindNode(1, { matrixStackIndex = 1, translation = { x = 0, y = 32, z = 0 }, transZero = false }),
  }, commands)
  local def = ModelDefinition.new({
    key = "fixture:nitro-slot",
    nodes = {
      {
        index = 0,
        name = "a",
        translation = { x = 0, y = 0, z = 0 },
        rotation = identity9(),
        scale = { x = 1, y = 1, z = 1 },
      },
      {
        index = 1,
        name = "b",
        translation = { x = 0, y = 0, z = 0 },
        rotation = identity9(),
        scale = { x = 1, y = 1, z = 1 },
      },
    },
    meshes = {
      {
        id = "m",
        nodeIndex = 1,
        materialIndex = 0,
        geometry = "fixtures/draw0.seg0.g4mesh",
        center = { 0, 2, 0 },
      },
    },
    materials = {
      {
        id = 0,
        name = "mat0",
        baseColor = { r = 255, g = 255, b = 255, a = 255 },
        alphaMode = "opaque",
        doubleSided = false,
      },
    },
    skins = {},
    animations = {},
    backend = {
      program = p,
      meshes = {
        m = {
          drawIndex = 0,
          positionSource = { slot = 1 },
          transformMode = "static",
          cullMode = "back",
          polygonMode = "modulation",
          polygonId = 0,
          lightMask = 5,
          translucentDepthWrite = false,
          depthEqual = false,
          polygonAlpha = 31,
        },
      },
    },
  })
  local instance = newInstance(def)
  instance:evaluatePose()
  local draw = instance.poseState.drawMatrices["m"]
  -- Slot 1 holds node 1's matrix (0,32,0) model units -> (0,2,0) tiles.
  Assert.equal(draw.position[14], 2)
end

-- A straddling mesh publishes one bend matrix per leading vertex:
-- M_post^-1 * M_source_i, so the draw's own position matrix maps the bent
-- vertex to where its pre-boundary matrix put it.
local function straddleDefinition(straddle, positionSource)
  local commands = {
    { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
    { opcode = 0x06, nodeIndex = 1, parentIndex = 1, flags = 0 },
    { opcode = 0x03, matrixSlot = 0 },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 0 },
    { opcode = 0x01 },
  }
  local p = program({
    bindNode(0, {
      matrixStackIndex = 0,
      translation = { x = 16, y = 0, z = 0 },
      transZero = false,
      rotation = { 0, 1, 0, -1, 0, 0, 0, 0, 1 },
      rotZero = false,
      scale = { x = 2, y = 3, z = 4 },
      scaleOne = false,
    }),
    bindNode(1, { matrixStackIndex = 1, translation = { x = 0, y = 32, z = 0 }, transZero = false }),
  }, commands)
  local def = singleMeshDefinition({
    program = p,
    animations = {},
    meshes = {
      m = {
        drawIndex = 0,
        positionSource = positionSource or "draw",
        straddle = straddle,
        transformMode = "static",
        cullMode = "back",
        polygonMode = "modulation",
        polygonId = 0,
        lightMask = 5,
        translucentDepthWrite = false,
        depthEqual = false,
        polygonAlpha = 31,
      },
    },
  })
  def.meshes[1].id = "m"
  return def
end

local function transformPoint(m, x, y, z)
  return m[1] * x + m[5] * y + m[9] * z + m[13],
    m[2] * x + m[6] * y + m[10] * z + m[14],
    m[3] * x + m[7] * y + m[11] * z + m[15]
end

function T.straddling_mesh_publishes_per_vertex_bends_to_the_pre_boundary_matrices()
  local def = straddleDefinition({ sources = { { slot = 1 }, "draw", { slot = 0 } } })
  local instance = newInstance(def)
  instance:evaluatePose()
  local pose = instance.poseState
  local draw = pose.drawMatrices["m"]
  Assert.equal(draw.straddle.count, 3)
  local sources = { pose.matrixSlots[1], draw.position, pose.matrixSlots[0] }
  for i = 1, 3 do
    for _, v in ipairs({ { 0.3, -0.4, 0.5 }, { 1, 2, 3 } }) do
      local bx, by, bz = transformPoint(draw.straddle.bends[i], v[1], v[2], v[3])
      local wx, wy, wz = transformPoint(draw.position, bx, by, bz)
      local ex, ey, ez = transformPoint(sources[i], v[1], v[2], v[3])
      Assert.near(wx, ex, 1e-9, "bend " .. i .. " x")
      Assert.near(wy, ey, 1e-9, "bend " .. i .. " y")
      Assert.near(wz, ez, 1e-9, "bend " .. i .. " z")
    end
  end
  -- A source equal to the mesh's own matrix needs no bend.
  for k = 1, 16 do
    Assert.near(draw.straddle.bends[2][k], (k - 1) % 5 == 0 and 1 or 0, 1e-9, "own-source bend is identity")
  end
  local items = instance:drawItems({ m = {} })
  Assert.equal(items[1].straddle, draw.straddle, "the draw item carries the pose bends")
end

function T.straddle_bends_reuse_scratch_storage_across_evaluations()
  local def = straddleDefinition({ sources = { { slot = 1 }, "draw" } })
  local instance = newInstance(def)
  instance:evaluatePose()
  local straddle = instance.poseState.drawMatrices["m"].straddle
  local first = straddle.bends[1]
  instance:evaluatePose()
  Assert.equal(instance.poseState.drawMatrices["m"].straddle, straddle)
  Assert.equal(straddle.bends[1], first)
  Assert.equal(straddle.count, 2)
end

function T.non_straddling_meshes_publish_no_bends()
  local instance = newInstance(singleMeshDefinition())
  instance:evaluatePose()
  Assert.isNil(instance.poseState.drawMatrices["draw0.seg0"].straddle)
  Assert.isNil(instance:drawItems({ ["draw0.seg0"] = {} })[1].straddle)
end

function T.a_straddle_naming_a_missing_slot_raises()
  local instance = newInstance(straddleDefinition({ sources = { { slot = 9 } } }))
  local ok, err = pcall(function()
    instance:evaluatePose()
  end)
  Assert.isTrue(not ok, "a missing matrix-stack slot must raise")
  Assert.equal(tostring(rawget(err, "code")), ErrorCodes.POSE_NITRO_SLOT_NOT_FOUND)
end

function T.a_snapshot_pose_copies_the_straddle_bends()
  local instance = newInstance(straddleDefinition({ sources = { { slot = 1 } } }))
  local snapshot = NitroPoseBackend.evaluate(instance)
  local live = NitroPoseBackend.evaluateInto(instance, NitroPoseBackend.newScratch(instance.definition))
  local copy = snapshot.drawMatrices["m"].straddle
  Assert.equal(copy.count, 1)
  Assert.deepEqual(copy.bends[1], live.drawMatrices["m"].straddle.bends[1])
  Assert.isTrue(copy ~= live.drawMatrices["m"].straddle, "the snapshot is independent storage")
end

-- The pose guard is defense in depth: the artifact gate rejects a serialized
-- clip without a compiled payload, but a definition assembled directly (a
-- hand-built IR record) can still carry one, so the pose backend raises
-- instead of pretending to animate it.
function T.uncompiled_joint_clips_raise()
  local clip = {
    id = "generic",
    name = "generic",
    category = "joint",
    kind = "trs",
    frameCount = 2,
    tracks = { { target = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBCA" },
  }
  local def = singleMeshDefinition({ animations = { clip } })
  local instance = newInstance(def)
  instance.animationState:attach(clip)
  local err = Assert.throws(function()
    instance:evaluatePose()
  end)
  Assert.equal(err.code, "POSE_NITRO_JOINT_CLIP_NOT_COMPILED")
end

-- A slot-source mesh naming a slot the program never wrote is a broken
-- compiled transform program: the draw's restore-stack snapshot cannot
-- resolve it, and drawing identity instead would silently misplace the
-- geometry. Only a nil source (baked billboard segments) resolves to
-- identity.
function T.slot_source_naming_an_unproduced_slot_raises()
  local def = singleMeshDefinition({
    meshes = {
      ["draw0.seg0"] = {
        drawIndex = 0,
        positionSource = { slot = 5 },
        transformMode = "static",
        cullMode = "back",
        polygonMode = "modulation",
        polygonId = 0,
        translucentDepthWrite = false,
        depthEqual = false,
        polygonAlpha = 31,
      },
    },
  })
  local instance = newInstance(def)
  local err = Assert.throws(function()
    instance:evaluatePose()
  end)
  Assert.equal(err.code, ErrorCodes.POSE_NITRO_SLOT_NOT_FOUND)
  Assert.equal(err.context.slot, 5)
end

function T.mesh_referencing_an_absent_draw_raises()
  local def = singleMeshDefinition({
    meshes = {
      ["draw0.seg0"] = {
        drawIndex = 7,
        positionSource = "draw",
        transformMode = "static",
        cullMode = "back",
        polygonMode = "modulation",
        polygonId = 0,
        translucentDepthWrite = false,
        depthEqual = false,
        polygonAlpha = 31,
      },
    },
  })
  local instance = newInstance(def)
  local err = Assert.throws(function()
    instance:evaluatePose()
  end)
  Assert.equal(err.code, "POSE_NITRO_DRAW_MISSING")
end

function T.clip_targets_without_definition_nodes_are_ignored()
  -- A clip that binds no definition node is rejected at play() time
  -- (ANIM_STATE_ZERO_BINDING), so the backend's permissive binding never
  -- sees an unmapped target: the play guard is the contract.
  local clip = transConstClip()
  clip.tracks = { { target = 1, targetIndex = 0 } }
  local instance = newInstance(singleMeshDefinition({ animations = { clip } }))
  local err = Assert.throws(function()
    instance:play("trans")
  end)
  Assert.equal(err.code, "ANIM_STATE_ZERO_BINDING")
end

function T.two_instances_animate_independently()
  local def = singleMeshDefinition()
  local a, b = newInstance(def), newInstance(def)
  a:play("trans")
  a:updateFixed()
  a:updateFixed() -- frame 2
  a:evaluatePose()
  b:evaluatePose()
  Assert.equal(a.poseState.drawMatrices["draw0.seg0"].position[13], 10 / 16)
  Assert.equal(b.poseState.drawMatrices["draw0.seg0"].position[13], 0)
end

-- The pose exposes the matrix-stack slots as of the end of the replay, in
-- engine units like the draw matrices (the matrix-slot visualization reads
-- them).
function T.pose_reports_the_matrix_slot_stack_in_tiles()
  local commands = {
    { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
    { opcode = 0x06, nodeIndex = 1, parentIndex = 1, flags = 0 },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 0 },
    { opcode = 0x01 },
  }
  local p = program({
    bindNode(0, { matrixStackIndex = 0, translation = { x = 16, y = 0, z = 0 }, transZero = false }),
    bindNode(1, { matrixStackIndex = 1, translation = { x = 0, y = 32, z = 0 }, transZero = false }),
  }, commands)
  local def = singleMeshDefinition({ program = p, animations = {} })
  local instance = newInstance(def)
  instance:evaluatePose()
  -- Slot 1 holds node 1's matrix (0,32,0) model units -> (0,2,0) tiles.
  Assert.equal(instance.poseState.matrixSlots[1][14], 2)
  Assert.equal(instance.poseState.matrixSlots[1][13], 0)
  Assert.equal(instance.poseState.matrixSlots[0][13], 1, "slot 0 holds node 0 at (1,0,0) tiles")
end

local function snapshotNumbers(m)
  local out = {}
  for i = 1, #m do
    out[i] = m[i]
  end
  return out
end

-- The in-place pose path reuses caller-owned storage with identical values:
-- repeated evaluations keep the same pose/draw containers while their
-- contents track the current frame, and stopping the clip resets the pose
-- to the bind state instead of retaining animated values.
function T.evaluate_into_reuses_pose_storage_with_identical_values()
  Assert.equal(type(NitroPoseBackend.newScratch), "function", "the backend owns reusable pose storage")
  Assert.equal(type(NitroPoseBackend.evaluateInto), "function", "the backend evaluates into caller scratch")
  local def = singleMeshDefinition()
  local instance = newInstance(def)
  instance:play("trans")
  instance:updateFixed()
  local scratch = NitroPoseBackend.newScratch(def)
  local live = NitroPoseBackend.evaluateInto(instance, scratch)
  local draw = assert(live.drawMatrices["draw0.seg0"])
  Assert.equal(draw.position[13], 10 / 16)

  local reference = NitroPoseBackend.evaluate(instance)
  local refDraw = assert(reference.drawMatrices["draw0.seg0"])
  Assert.deepEqual(snapshotNumbers(draw.position), snapshotNumbers(refDraw.position))
  Assert.deepEqual(snapshotNumbers(draw.direction), snapshotNumbers(refDraw.direction))
  Assert.deepEqual(snapshotNumbers(live.nodeMatrices[0]), snapshotNumbers(reference.nodeMatrices[0]))
  Assert.deepEqual(snapshotNumbers(live.matrixSlots[0]), snapshotNumbers(reference.matrixSlots[0]))

  local position = draw.position
  instance:updateFixed()
  local again = NitroPoseBackend.evaluateInto(instance, scratch)
  Assert.isTrue(again == live, "repeated evaluation reuses the same pose containers")
  Assert.isTrue(again.drawMatrices["draw0.seg0"] == draw, "draw records keep their identity")
  Assert.isTrue(draw.position == position, "draw matrices keep their identity")

  instance:stop("trans")
  local reset = NitroPoseBackend.evaluateInto(instance, scratch)
  Assert.isTrue(reset == live, "the reset reuses the same pose containers")
  Assert.equal(reset.drawMatrices["draw0.seg0"].position[13], 0, "stopping the clip restores the bind pose")
  Assert.isNil(reset.nodeVisible[0], "no stale visibility survives the reset")
end

-- A stable single-joint animation keeps the same pose containers with
-- values identical to the allocating snapshot path. Heap behavior below the
-- sampling seam (transform-program replay) is owned elsewhere, so this test
-- asserts values and container identity only.
function T.warmed_single_joint_evaluation_reuses_intermediary_storage()
  local def = singleMeshDefinition()
  local instance = newInstance(def)
  instance:play("trans")
  instance:updateFixed()
  local scratch = NitroPoseBackend.newScratch(def)

  local function liveNumbers(pose)
    local draw = assert(pose.drawMatrices["draw0.seg0"])
    return {
      position = snapshotNumbers(draw.position),
      direction = snapshotNumbers(draw.direction),
      node = snapshotNumbers(assert(pose.nodeMatrices[0])),
    }
  end

  local live = NitroPoseBackend.evaluateInto(instance, scratch)
  local reference = NitroPoseBackend.evaluate(instance)
  local expected = liveNumbers(reference)
  local actual = liveNumbers(live)
  Assert.deepEqual(actual.position, expected.position)
  Assert.deepEqual(actual.direction, expected.direction)
  Assert.deepEqual(actual.node, expected.node)

  instance:updateFixed()
  local advanced = NitroPoseBackend.evaluateInto(instance, scratch)
  local advancedReference = NitroPoseBackend.evaluate(instance)
  Assert.deepEqual(liveNumbers(advanced).position, liveNumbers(advancedReference).position)

  local draw = assert(live.drawMatrices["draw0.seg0"])
  local position = draw.position
  for _ = 1, 50 do
    NitroPoseBackend.evaluateInto(instance, scratch)
  end

  local again = NitroPoseBackend.evaluateInto(instance, scratch)
  Assert.isTrue(again == live, "warmed evaluation reuses the same pose containers")
  Assert.isTrue(again.drawMatrices["draw0.seg0"] == draw, "warmed evaluation reuses the same draw records")
  Assert.isTrue(draw.position == position, "warmed evaluation reuses the same draw matrices")
  Assert.deepEqual(liveNumbers(again).position, liveNumbers(advancedReference).position)
end

-- The joint sampling/composition seam reuses its scratch storage while
-- matching the allocating path.
function T.warmed_joint_sampling_composition_reuses_scratch_storage()
  local def = singleMeshDefinition()
  local instance = newInstance(def)
  instance:play("trans")
  instance:updateFixed()
  local poseProgram = assert(def.backend.program)
  local jointCategory = AnimationClip.CATEGORIES.joint
  local attachmentsOut = {}
  local sampler = CompiledNsbcaSampler.newScratch()
  local srtScratch = NitroJointState.newScratch()
  local bindSrt = poseProgram.nodes[1]

  local function runSeam()
    local attachments = instance.animationState:attachmentsInto(jointCategory, attachmentsOut)
    for _, attachment in ipairs(attachments) do
      for _, track in ipairs(attachment.clip.tracks) do
        local nodeIndex = attachment.binding.map[track.target]
        if nodeIndex ~= nil and poseProgram.nodes[nodeIndex + 1] then
          local result =
            CompiledNsbcaSampler.sampleInto(sampler, attachment.clip, track.targetIndex, attachment.player.frameFx)
          NitroJointState.srtFromBlendInto(srtScratch, result, poseProgram.nodes[nodeIndex + 1])
        end
      end
    end
  end

  runSeam()
  local firstResult = sampler.result
  local firstTrans, firstRot, firstScale = firstResult.trans, firstResult.rot, firstResult.scale
  local firstSrt = srtScratch.srt
  local firstTranslation = srtScratch.srt.translation
  Assert.isTrue(#attachmentsOut == 1, "the fixture carries one joint attachment")
  local attachment = attachmentsOut[1]
  local track = attachment.clip.tracks[1]
  local expectedResult = CompiledNsbcaSampler.sample(attachment.clip, track.targetIndex, attachment.player.frameFx)
  Assert.deepEqual({ firstResult.trans[1], firstResult.trans[2], firstResult.trans[3] }, {
    expectedResult.trans[1],
    expectedResult.trans[2],
    expectedResult.trans[3],
  })
  local expectedSrt = NitroJointState.srtFromBlend(expectedResult, bindSrt)
  Assert.deepEqual(
    { firstSrt.translation.x, firstSrt.translation.y, firstSrt.translation.z },
    { expectedSrt.translation.x, expectedSrt.translation.y, expectedSrt.translation.z }
  )

  runSeam()
  Assert.isTrue(sampler.result == firstResult, "repeated sampling reuses the same result")
  Assert.isTrue(sampler.result.trans == firstTrans, "repeated sampling reuses the translation array")
  Assert.isTrue(sampler.result.rot == firstRot, "repeated sampling reuses the rotation array")
  Assert.isTrue(sampler.result.scale == firstScale, "repeated sampling reuses the scale array")
  Assert.isTrue(srtScratch.srt == firstSrt, "repeated composition reuses the same record")
  Assert.isTrue(srtScratch.srt.translation == firstTranslation, "repeated composition reuses the translation storage")
end

-- The allocating snapshot never aliases the live pose: stopping the clip
-- and re-evaluating in place resets the live containers while the earlier
-- snapshot keeps its values.
function T.evaluate_snapshot_is_never_mutated_by_later_evaluation()
  local def = singleMeshDefinition()
  local instance = newInstance(def)
  instance:play("trans")
  instance:updateFixed()
  local snapshot = NitroPoseBackend.evaluate(instance)
  Assert.equal(snapshot.drawMatrices["draw0.seg0"].position[13], 10 / 16)
  Assert.equal(snapshot.nodeMatrices[0][13], 10)
  instance:stop("trans")
  local scratch = NitroPoseBackend.newScratch(def)
  local live = NitroPoseBackend.evaluateInto(instance, scratch)
  Assert.equal(live.drawMatrices["draw0.seg0"].position[13], 0, "stopping the clip restores the bind pose")
  Assert.equal(snapshot.drawMatrices["draw0.seg0"].position[13], 10 / 16, "the snapshot keeps its draw values")
  Assert.equal(snapshot.nodeMatrices[0][13], 10, "the snapshot keeps its node values")
end

local function zeroRot()
  return { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
end

-- The reusable SRT composition matches the allocating composition value
-- for value while reusing its storage across calls.
function T.reusable_srt_composition_matches_the_snapshot_path()
  local F = JointAnimBlend.FROM_MODEL
  local bind = bindNode(0, {
    translation = { x = 3, y = 4, z = 5 },
    rotation = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
    scale = { x = 2, y = 2, z = 2 },
    inverseScale = { x = 0.5, y = 0.5, z = 0.5 },
  })
  -- Translation and scale sample; rotation resolves from the model.
  local result = {
    flags = F.rot,
    trans = { 4096, 8192, -4096 },
    rot = zeroRot(),
    scale = { 8192, 8192, 8192 },
    scaleEx = { 2048, 2048, 2048 },
  }
  local scratch = NitroJointState.newScratch()
  local srt = NitroJointState.srtFromBlendInto(scratch, result, bind)
  Assert.isTrue(srt == scratch.srt, "composition reuses the scratch record")
  local expected = NitroJointState.srtFromBlend(result, bind)
  Assert.deepEqual(
    { srt.translation.x, srt.translation.y, srt.translation.z },
    { expected.translation.x, expected.translation.y, expected.translation.z }
  )
  Assert.deepEqual(srt.rotation, expected.rotation)
  Assert.deepEqual({ srt.scale.x, srt.scale.y, srt.scale.z }, { expected.scale.x, expected.scale.y, expected.scale.z })
  Assert.deepEqual(
    { srt.inverseScale.x, srt.inverseScale.y, srt.inverseScale.z },
    { expected.inverseScale.x, expected.inverseScale.y, expected.inverseScale.z }
  )
  Assert.equal(srt.translation.x, 1)
  Assert.equal(srt.translation.z, -1)
  Assert.equal(srt.scale.x, 2)
  Assert.equal(srt.inverseScale.x, 0.5)
  Assert.equal(srt.matrixStackIndex, expected.matrixStackIndex)

  local translation, rotation = srt.translation, srt.rotation
  local again = NitroJointState.srtFromBlendInto(scratch, result, bind)
  Assert.isTrue(again == srt, "repeated composition reuses the same record")
  Assert.isTrue(srt.translation == translation, "the translation storage keeps its identity")
  Assert.isTrue(srt.rotation == rotation, "the rotation storage keeps its identity")
end

-- Inverse-scale presence toggles without losing the retained buffer: a
-- bind without inverse scale publishes nil, and the next present bind
-- reuses the same buffer with fresh values instead of the stale ones.
function T.reusable_srt_composition_toggles_inverse_scale_presence()
  local F = JointAnimBlend.FROM_MODEL
  local withInv = bindNode(0, {
    translation = { x = 1, y = 0, z = 0 },
    scale = { x = 2, y = 2, z = 2 },
    inverseScale = { x = 0.5, y = 0.5, z = 0.5 },
  })
  local withoutInv = bindNode(0, {
    translation = { x = 1, y = 0, z = 0 },
    scale = { x = 2, y = 2, z = 2 },
  })
  local allFromModel = {
    flags = F.trans + F.rot + F.scale,
    trans = { 0, 0, 0 },
    rot = zeroRot(),
    scale = { 0, 0, 0 },
    scaleEx = { 0, 0, 0 },
  }
  local scratch = NitroJointState.newScratch()
  local first = NitroJointState.srtFromBlendInto(scratch, allFromModel, withInv)
  local buffer = assert(first.inverseScale, "a present bind inverse scale publishes the retained buffer")
  Assert.isTrue(buffer ~= withInv.inverseScale, "from-model values are copied, never aliased")
  Assert.equal(buffer.x, 0.5)
  local second = NitroJointState.srtFromBlendInto(scratch, allFromModel, withoutInv)
  Assert.isNil(second.inverseScale, "an absent bind inverse scale publishes nil")
  local third = NitroJointState.srtFromBlendInto(scratch, allFromModel, withInv)
  local thirdInv = assert(third.inverseScale, "the retained buffer survives the nil transition")
  Assert.isTrue(thirdInv == buffer, "the surviving buffer is the same retained storage")
  Assert.equal(thirdInv.x, 0.5, "the buffer carries fresh values, not stale ones")
end

-- ---- ordered multiple joint attachments ----

-- A constant-translation joint clip over the given node targets. `specs`
-- carries { node, x, y, z } entries in model units; each becomes one
-- track and one compiled target. Clips of distinct kinds can play
-- together (the state rejects only a second attachment of the same kind);
-- the pose backend applies the active joint attachments in attach order.
local function constTransClip(id, name, kind, specs)
  local tracks, targets = {}, {}
  for i, spec in ipairs(specs) do
    tracks[i] = { target = spec.node, targetIndex = i - 1 }
    targets[i] = {
      nodeIndex = spec.node,
      channels = {
        trans = {
          x = { source = "constant", value = spec.x * 4096 },
          y = { source = "constant", value = spec.y * 4096 },
          z = { source = "constant", value = spec.z * 4096 },
        },
        rot = { source = "model" },
        scale = {
          x = { source = "model" },
          y = { source = "model" },
          z = { source = "model" },
        },
      },
    }
  end
  return {
    id = id,
    name = name,
    category = "joint",
    kind = kind,
    frameCount = 8,
    tracks = tracks,
    semanticNames = {},
    source = { type = "nitro", format = "NSBCA" },
    compiled = {
      anmFlags = 0,
      rotData = {},
      pivotData = {},
      targets = targets,
    },
  }
end

local function twoNodeProgram()
  return program({ bindNode(0), bindNode(1) }, {
    { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
    { opcode = 0x06, nodeIndex = 1, parentIndex = 0, flags = 0 },
    { opcode = 0x02, nodeIndex = 0, visible = true },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 0 },
    { opcode = 0x02, nodeIndex = 1, visible = true },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 1 },
    { opcode = 0x01 },
  })
end

local function twoNodeMeshState(drawIndex)
  return {
    drawIndex = drawIndex,
    positionSource = "draw",
    transformMode = "static",
    cullMode = "back",
    polygonMode = "modulation",
    polygonId = 0,
    lightMask = 5,
    translucentDepthWrite = false,
    depthEqual = false,
    polygonAlpha = 31,
  }
end

local function twoNodeDefinition(clips)
  return ModelDefinition.new({
    key = "fixture:nitro-duet",
    nodes = {
      {
        index = 0,
        name = "root",
        translation = { x = 0, y = 0, z = 0 },
        rotation = identity9(),
        scale = { x = 1, y = 1, z = 1 },
      },
      {
        index = 1,
        name = "arm",
        translation = { x = 0, y = 0, z = 0 },
        rotation = identity9(),
        scale = { x = 1, y = 1, z = 1 },
      },
    },
    meshes = {
      {
        id = "root.seg",
        nodeIndex = 0,
        materialIndex = 0,
        geometry = "fixtures/root.seg.g4mesh",
        center = { 1, 0, 1 },
      },
      {
        id = "arm.seg",
        nodeIndex = 1,
        materialIndex = 0,
        geometry = "fixtures/arm.seg.g4mesh",
        center = { 0, 1, 0 },
      },
    },
    materials = {
      {
        id = 0,
        name = "mat0",
        baseColor = { r = 255, g = 255, b = 255, a = 255 },
        alphaMode = "opaque",
        doubleSided = false,
        polygonAlpha = 31,
        texMtxMode = 0,
        texWidth = 0,
        texHeight = 0,
      },
    },
    skins = {},
    animations = clips,
    backend = {
      program = twoNodeProgram(),
      meshes = {
        ["root.seg"] = twoNodeMeshState(0),
        ["arm.seg"] = twoNodeMeshState(1),
      },
    },
  })
end

-- Two joint attachments of distinct kinds play together: overlapping node
-- tracks resolve in attach order (the later attachment wins) while
-- disjoint tracks apply independently, and removing the later attachment
-- restores the earlier pose with no retained transforms.
function T.ordered_joint_attachments_apply_in_attach_order_with_last_wins()
  local base = constTransClip("fixture:base", "base", "trs", { { node = 0, x = 10, y = 0, z = 0 } })
  local overlay = constTransClip("fixture:overlay", "overlay", "overlay", {
    { node = 0, x = 20, y = 0, z = 0 },
    { node = 1, x = 0, y = 32, z = 0 },
  })
  local instance = newInstance(twoNodeDefinition({ base, overlay }))
  instance:play("base")
  local overlayHandle = instance:play("overlay")
  instance:evaluatePose()
  local draws = instance.poseState.drawMatrices
  Assert.equal(draws["root.seg"].position[13], 20 / 16, "the later attachment wins the shared node")
  Assert.equal(draws["arm.seg"].position[14], 2, "the disjoint node applies independently")

  instance:stop(overlayHandle)
  instance:evaluatePose()
  local reset = instance.poseState.drawMatrices
  Assert.equal(reset["root.seg"].position[13], 10 / 16, "removing the overlay restores the base node")
  Assert.equal(
    reset["arm.seg"].position[13],
    10 / 16,
    "the child still follows its parent's base translation through the hierarchy"
  )
  Assert.equal(reset["arm.seg"].position[14], 0, "no stale overlay translation survives the removal")
  Assert.isNil(instance.poseState.nodeVisible[0], "no stale visibility survives the removal")
  Assert.isNil(instance.poseState.nodeVisible[1], "no stale visibility survives the removal")
end

-- An animated parent/child hierarchy reaches both the static and the
-- billboard render paths unchanged: the static mesh draws under the
-- composed child matrix while the billboard mesh reports the captured
-- base, and warmed replays reuse the same pose containers without
-- retaining animated values after the clip stops.
function T.animated_hierarchy_reaches_static_and_billboard_draw_items()
  local p = program({
    bindNode(0),
    bindNode(1, { translation = { x = 32, y = 0, z = 0 }, transZero = false }),
  }, {
    { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
    { opcode = 0x02, nodeIndex = 0, visible = true },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 0 },
    { opcode = 0x06, nodeIndex = 1, parentIndex = 0, flags = 0 },
    { opcode = 0x02, nodeIndex = 1, visible = true },
    { opcode = 0x07, option = 0, optionBits = 0 },
    { opcode = 0x04, materialIndex = 0 },
    { opcode = 0x05, shapeIndex = 1 },
    { opcode = 0x01 },
  })
  local base = constTransClip("fixture:base", "base", "trs", { { node = 0, x = 10, y = 0, z = 0 } })
  local def = ModelDefinition.new({
    key = "fixture:nitro-hierarchy",
    nodes = {
      {
        index = 0,
        name = "root",
        translation = { x = 0, y = 0, z = 0 },
        rotation = identity9(),
        scale = { x = 1, y = 1, z = 1 },
      },
      {
        index = 1,
        name = "arm",
        translation = { x = 0, y = 0, z = 0 },
        rotation = identity9(),
        scale = { x = 1, y = 1, z = 1 },
      },
    },
    meshes = {
      {
        id = "root.seg",
        nodeIndex = 0,
        materialIndex = 0,
        geometry = "fixtures/root.seg.g4mesh",
        center = { 1, 0, 1 },
      },
      {
        id = "arm.seg",
        nodeIndex = 1,
        materialIndex = 0,
        geometry = "fixtures/arm.seg.g4mesh",
        center = { 0, 1, 0 },
      },
    },
    materials = {
      {
        id = 0,
        name = "mat0",
        baseColor = { r = 255, g = 255, b = 255, a = 255 },
        alphaMode = "opaque",
        doubleSided = false,
        polygonAlpha = 31,
        texMtxMode = 0,
        texWidth = 0,
        texHeight = 0,
      },
    },
    skins = {},
    animations = { base },
    backend = {
      program = p,
      meshes = {
        ["root.seg"] = twoNodeMeshState(0),
        ["arm.seg"] = {
          drawIndex = 1,
          positionSource = nil,
          transformMode = "billboard",
          cullMode = "back",
          polygonMode = "modulation",
          polygonId = 0,
          lightMask = 5,
          translucentDepthWrite = false,
          depthEqual = false,
          polygonAlpha = 31,
        },
      },
    },
  })
  local instance = newInstance(def)
  instance:play("base")
  instance:updateFixed()
  local scratch = NitroPoseBackend.newScratch(def)
  local live = NitroPoseBackend.evaluateInto(instance, scratch)
  -- Production wires the evaluated pose onto the instance (evaluatePose);
  -- the test performs the same assignment so drawItems reads this pose.
  instance.poseState = live
  local items = instance:drawItems({ ["root.seg"] = {}, ["arm.seg"] = {} })
  Assert.equal(#items, 2)
  -- The static mesh draws under the animated parent translation.
  Assert.equal(items[1].transform[13], 10 / 16)
  Assert.deepEqual(items[1].modelNormal, identity9())
  -- The billboard mesh reports the composed child base (10 + 32).
  Assert.equal(items[2].billboardBase[13], 42 / 16)
  Assert.deepEqual(items[2].billboardCenter, { 42 / 16, 0, 0 })
  Assert.deepEqual(items[2].billboardScale, { 1, 1, 1 })
  Assert.deepEqual(items[2].modelNormal, identity9())

  local snapshot = NitroPoseBackend.evaluate(instance)
  local again = NitroPoseBackend.evaluateInto(instance, scratch)
  Assert.isTrue(again == live, "warmed replay reuses the same pose containers")
  Assert.equal(again.drawMatrices["root.seg"].position[13], 10 / 16)

  instance:stop("base")
  local reset = NitroPoseBackend.evaluateInto(instance, scratch)
  instance.poseState = reset
  Assert.isTrue(reset == live, "the reset reuses the same pose containers")
  Assert.equal(reset.drawMatrices["root.seg"].position[13], 0, "stopping the clip restores the bind pose")
  Assert.equal(snapshot.drawMatrices["root.seg"].position[13], 10 / 16, "the snapshot keeps its animated values")
  local resetItems = instance:drawItems({ ["root.seg"] = {}, ["arm.seg"] = {} })
  Assert.equal(resetItems[1].transform[13], 0, "no stale animated transform survives the reset")
end

-- The compiled-clip guard still fires per attachment when several joint
-- attachments play: an uncompiled later attachment raises instead of
-- silently keeping the earlier node's values.
function T.uncompiled_later_joint_attachment_still_raises()
  local base = constTransClip("fixture:base", "base", "trs", { { node = 0, x = 10, y = 0, z = 0 } })
  local broken = {
    id = "fixture:broken",
    name = "broken",
    category = "joint",
    kind = "overlay",
    frameCount = 2,
    tracks = { { target = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBCA" },
  }
  local instance = newInstance(twoNodeDefinition({ base, broken }))
  instance:play("base")
  instance:play("broken")
  local err = Assert.throws(function()
    instance:evaluatePose()
  end)
  Assert.equal(err.code, "POSE_NITRO_JOINT_CLIP_NOT_COMPILED")
end

-- Repeated integral phases reuse the retained evaluation instead of
-- replaying the backend: an unchanged pose performs no backend work, a
-- revisited frame restores the exact evaluator output (matching the
-- detached snapshot path), live pose storage stays per-instance, and
-- exceeding the sample bound changes no values.
function T.repeated_integral_phases_restore_the_exact_evaluator_output()
  local def = singleMeshDefinition()
  local a = newInstance(def)
  local shifted = {
    1,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    1,
    0,
    5,
    0,
    2,
    1,
  }
  local b = ModelInstance.new(def, { transform = shifted })
  a:play("trans")
  b:play("trans")
  local calls = 0
  local realEvaluateInto = NitroPoseBackend.evaluateInto
  NitroPoseBackend.evaluateInto = function(instance, scratch)
    calls = calls + 1
    return realEvaluateInto(instance, scratch)
  end
  local ok, failure = pcall(function()
    a:updateFixed() -- frame 1
    a:evaluatePose()
    local frame1 = snapshotNumbers(a.poseState.drawMatrices["draw0.seg0"].position)
    a:updateFixed() -- frame 2
    a:evaluatePose()
    Assert.equal(calls, 2, "each changed frame evaluates once")
    a:evaluatePose() -- no advance: the retained evaluation covers it
    Assert.equal(calls, 2, "an unchanged pose performs no backend work")
    -- Revisit frame 1 through a direct seek: the restored pose matches
    -- the detached evaluator output exactly.
    a.animationState:attachments("joint")[1].player.frameFx = 1 * 0x1000
    a:evaluatePose()
    local revived = snapshotNumbers(a.poseState.drawMatrices["draw0.seg0"].position)
    Assert.deepEqual(revived, frame1, "the revisited frame restores its exact pose")
    local expected = NitroPoseBackend.evaluate(a)
    Assert.deepEqual(
      revived,
      snapshotNumbers(expected.drawMatrices["draw0.seg0"].position),
      "the retained pose matches the detached snapshot path"
    )
    -- Live pose storage stays per-instance: mutating one instance never
    -- leaks into the other's retained state, and a changed input restores
    -- the retained pose over the mutated live storage.
    a.poseState.drawMatrices["draw0.seg0"].position[13] = 12345
    b:updateFixed()
    b:evaluatePose()
    Assert.equal(b.poseState.drawMatrices["draw0.seg0"].position[13], 10 / 16)
    a:updateFixed() -- frame 2: a changed input re-evaluates live
    a:evaluatePose()
    Assert.isFalse(
      a.poseState.drawMatrices["draw0.seg0"].position[13] == 12345,
      "a changed input re-evaluates over mutated live storage"
    )
    a.animationState:attachments("joint")[1].player.frameFx = 1 * 0x1000
    a:evaluatePose()
    Assert.deepEqual(
      snapshotNumbers(a.poseState.drawMatrices["draw0.seg0"].position),
      revived,
      "revisiting restores the retained pose over mutated live storage"
    )
    -- Placement stays independent across the shared definition.
    local bItems = b:drawItems({ ["draw0.seg0"] = {} })
    Assert.equal(bItems[1].transform[13], 10 / 16 + 5, "the second instance keeps its own placement")
    -- Exceed the sample bound with distinct direct seeks, then revisit:
    -- eviction changes no values.
    for frame = 9, 30 do
      a.animationState:attachments("joint")[1].player.frameFx = frame * 0x1000
      a:evaluatePose()
    end
    a.animationState:attachments("joint")[1].player.frameFx = 1 * 0x1000
    a:evaluatePose()
    Assert.deepEqual(
      snapshotNumbers(a.poseState.drawMatrices["draw0.seg0"].position),
      frame1,
      "values stay exact after eviction"
    )
  end)
  NitroPoseBackend.evaluateInto = realEvaluateInto
  if not ok then
    error(failure, 0)
  end
end

return { tests = T }
