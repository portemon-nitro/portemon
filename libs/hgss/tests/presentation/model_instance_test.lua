-- ModelInstance: pose evaluation, semantic playback, and production draw
-- items over the nitro runtime. All math here is pure: the render smoke test
-- in model_instance_render_test exercises the actual FieldRenderer.

local Assert = require("tests.support.Assert")
local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local BillboardTransform = require("libs.hgss.src.presentation.BillboardTransform")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local NitroModelFixture = require("tests.support.NitroModelFixture")

local T = {}

local function throwsCode(code, fn)
  local ok, err = pcall(fn)
  Assert.isFalse(ok, "expected error " .. code)
  Assert.equal(type(err) == "table" and err.code or err, code)
end

local function newInstance(opts)
  return ModelInstance.new(NitroModelFixture.doorDefinition(), opts)
end

-- A door definition whose material carries a texture, so effectiveMaterial
-- exercises the resolveImage callback (untextured materials never call it).
local function texturedDoorDefinition()
  local def = NitroModelFixture.doorDefinition()
  def.materials[1] = {
    id = 0,
    name = "wall",
    baseColor = { r = 255, g = 255, b = 255, a = 255 },
    alphaMode = "opaque",
    doubleSided = false,
    polygonAlpha = 31,
    texMtxMode = 0,
    texture = "wall.png",
    texWidth = 64,
    texHeight = 64,
  }
  return def
end

local function rendersFor(def)
  local renders = {}
  for _, mesh in ipairs(def.meshes) do
    renders[mesh.id] = { id = mesh.id }
  end
  return renders
end

-- The swing clip's rotation cell [1] (row 0, col 0) of the door draw matrix.
local function swingCell(instance)
  local draw = instance.poseState.drawMatrices["draw0.seg0"]
  return draw.position[1]
end

-- ---- playback and pose ----

function T.play_resolves_semantic_names()
  local instance = newInstance()
  local handle = instance:play("door.open")
  Assert.equal(type(handle), "table", "play returns the attachment handle")
  Assert.equal(handle.clip.name, "DoorOpen")
  Assert.equal(#instance.animationState:attachments("joint"), 1)
  throwsCode("ANIM_INSTANCE_UNKNOWN_ANIMATION", function()
    return instance:play("no.such.clip")
  end)
end

function T.bind_pose_is_the_identity_draw()
  local instance = newInstance()
  local pose = instance:evaluatePose()
  Assert.near(pose.nodeMatrices[0][1], 1, 1e-9)
  Assert.isNil(pose.nodeVisible[0], "no visibility animation: the node stays visible")
  Assert.near(swingCell(instance), 1, 1e-9)
end

function T.rigid_node_animation_moves_the_draw()
  local instance = newInstance()
  instance:play("door.open")
  instance:updateFixed() -- frame 1
  instance:evaluatePose()
  local c1 = swingCell(instance)
  Assert.isTrue(c1 < 1, "the swinging door rotates away from the bind pose")

  for _ = 1, 6 do
    instance:updateFixed()
  end
  instance:evaluatePose()
  local c7 = swingCell(instance)
  Assert.isTrue(c7 < c1, "the swing continues toward the peak")
  -- The final frame's rotation differs from the bind pose.
  Assert.isTrue(math.abs(c7 - 1) > 0.01)
end

function T.two_instances_animate_independently()
  local a, b = newInstance(), newInstance()
  a:play("door.open")
  b:play("door.open")
  for _ = 1, 3 do
    a:updateFixed()
    b:updateFixed()
  end
  for _ = 1, 4 do
    a:updateFixed()
  end
  a:evaluatePose()
  b:evaluatePose()
  -- a at frame 7, b at frame 3: the shared clip cannot couple their
  -- playback; their rotation cells must differ from each other and from the
  -- bind pose.
  local ma, mb = swingCell(a), swingCell(b)
  Assert.isTrue(ma < 1 and mb < 1, "both instances rotated off the bind pose")
  Assert.isFalse(ma == mb, "per-instance playback state")
end

-- Two placements of one definition playing the same clip at the same
-- exact frame share one definition-local sample: the second evaluation
-- reuses the first sample's values, and mutating one restored pose never
-- changes the other's arrays.
function T.shared_clip_at_same_frame_reuses_definition_sample()
  local NitroPoseBackend = require("libs.hgss.src.presentation.NitroPoseBackend")
  local definition = NitroModelFixture.doorDefinition()
  local a, b = ModelInstance.new(definition), ModelInstance.new(definition)
  a:play("door.open")
  b:play("door.open")
  for _ = 1, 3 do
    a:updateFixed()
    b:updateFixed()
  end
  local calls = 0
  local original = NitroPoseBackend.evaluateInto
  NitroPoseBackend.evaluateInto = function(...)
    calls = calls + 1
    return original(...)
  end
  local ok, err = pcall(function()
    a:evaluatePose()
    local afterFirst = calls
    b:evaluatePose()
    Assert.equal(calls, afterFirst, "the same clip/frame/binding hits the shared sample")
    Assert.near(swingCell(a), swingCell(b), 1e-9, "the shared sample restores identical values")
    a.poseState.drawMatrices["draw0.seg0"].position[1] = 12345
    Assert.isFalse(
      b.poseState.drawMatrices["draw0.seg0"].position[1] == 12345,
      "restored samples are independent copies"
    )
  end)
  NitroPoseBackend.evaluateInto = original
  if not ok then
    error(err, 0)
  end
end

function T.stop_by_handle()
  local instance = newInstance()
  local handle = instance:play("door.open")
  Assert.equal(instance:stop(handle), 1)
  Assert.equal(#instance.animationState:attachments("joint"), 0)
end

function T.play_validates_loop_options()
  local instance = ModelInstance.new(NitroModelFixture.doorDefinition())
  local ok = pcall(instance.play, instance, "door.open", { loopMode = "bounce" })
  Assert.isFalse(ok, "unknown loop mode is a programming error")
  Assert.equal(#instance.animationState:attachments("joint"), 0, "failed plays attach nothing")
end

-- ---- draw items ----

function T.draw_items_carry_pose_transforms()
  local instance = newInstance()
  instance:play("door.open")
  instance:updateFixed()
  instance:evaluatePose()
  local items = instance:drawItems(rendersFor(instance.definition))
  Assert.equal(#items, 1)
  Assert.near(items[1].transform[1], swingCell(instance), 1e-9, "the draw transform carries the pose")
  Assert.deepEqual(
    items[1].modelNormal,
    Matrix3.modelNormal(items[1].transform),
    "the draw item carries the inverse-transpose of its produced transform"
  )
  -- The per-segment polygon state rides on the item.
  Assert.equal(items[1].cullMode, "back")
  Assert.equal(items[1].polygonMode, "modulation")
  Assert.equal(items[1].polygonId, 0)
  Assert.equal(items[1].translucentDepthWrite, false)
  Assert.equal(items[1].lightMask, 5)
end

-- A mesh without straddle provenance renders under the current transform
-- and ordinary normal, with no bends on its item.
function T.non_straddling_items_use_the_current_transform_and_normal()
  local def = NitroModelFixture.doorDefinition()
  local instance = ModelInstance.new(def)
  instance:evaluatePose()
  local draw = instance.poseState.drawMatrices["draw0.seg0"]
  local current = Matrix4.multiply(Matrix4.rotateY(math.pi / 3), Matrix4.scale(2, 1, 1))
  draw.position = current

  local residentMesh = {}
  local items = instance:drawItems({ [def.meshes[1].id] = residentMesh })
  Assert.equal(#items, 1)
  Assert.equal(items[1].mesh, residentMesh)
  Assert.deepEqual(items[1].transform, current)
  Assert.deepEqual(items[1].modelNormal, Matrix3.modelNormal(current))
  Assert.isNil(items[1].straddle, "a non-straddling item carries no bends")
end

-- The effective material reads the record's optional colors block (the four
-- DS base-material registers the dynamic compiler emits) per component even
-- before any evaluation -- the initial material state carries the record's
-- channels, not a baseColor reconstruction; records without the block keep
-- the baseColor fallback.
function T.effective_material_reads_per_component_colors_before_evaluation()
  local def = NitroModelFixture.doorDefinition()
  def.materials[1].colors = {
    diffuse = { r = 255, g = 0, b = 0 },
    ambient = { r = 0, g = 255, b = 0 },
    specular = { r = 0, g = 0, b = 255 },
    emission = { r = 123, g = 123, b = 123 },
  }
  local instance = ModelInstance.new(def)
  local m = instance:effectiveMaterial(0)
  Assert.deepEqual(m.matDiffuse, { 1, 0, 0 })
  Assert.deepEqual(m.matAmbient, { 0, 1, 0 })
  Assert.deepEqual(m.matSpecular, { 0, 0, 1 })
  Assert.near(m.matEmission[1], 123 / 255, 1e-9)
  Assert.near(m.matEmission[2], 123 / 255, 1e-9)
  Assert.near(m.matEmission[3], 123 / 255, 1e-9)
end

-- A complete backend record is consulted, not defaulted: distinctive values
-- land on the item unchanged.
function T.draw_items_honor_the_backend_records_draw_values()
  local def = NitroModelFixture.doorDefinition()
  local draw = def.backend.meshes["draw0.seg0"]
  draw.polygonMode = "decal"
  draw.polygonId = 3
  draw.cullMode = "front"
  draw.translucentDepthWrite = true
  draw.depthEqual = true
  local instance = ModelInstance.new(def)
  instance:evaluatePose()
  local items = instance:drawItems(rendersFor(def))
  Assert.equal(items[1].polygonMode, "decal")
  Assert.equal(items[1].polygonId, 3)
  Assert.equal(items[1].cullMode, "front")
  Assert.equal(items[1].translucentDepthWrite, true)
  Assert.equal(items[1].depthEqual, true)
end

function T.draw_items_compose_the_instance_transform()
  local def = NitroModelFixture.doorDefinition()
  def.meshes[1].center = { 1, 1, 0 }
  local instance = ModelInstance.new(def, {
    transform = Matrix4.translate(10, 0, 20),
  })
  instance:evaluatePose()
  local items = instance:drawItems(rendersFor(instance.definition))
  Assert.equal(#items, 1)
  Assert.equal(items[1].transform[13], 10)
  Assert.equal(items[1].transform[15], 20)
  Assert.deepEqual(items[1].modelNormal, { 1, 0, 0, 0, 1, 0, 0, 0, 1 })
  local nextItems = instance:drawItems(rendersFor(instance.definition))
  Assert.equal(items[1].modelNormal, nextItems[1].modelNormal, "translation-only draws share one identity normal")
  -- The center stays model-local: the render queue transforms it once.
  Assert.deepEqual(items[1].center, { 1, 1, 0 })
end

-- A zero-scale item transform (hidden geometry) still yields a draw item
-- with identity normals instead of raising; an invertible non-uniform
-- scale still yields the computed inverse-transpose normal.
function T.singular_item_transform_yields_identity_normals()
  local def = NitroModelFixture.doorDefinition()
  local instance = ModelInstance.new(def)
  instance:evaluatePose()
  local draw = instance.poseState.drawMatrices["draw0.seg0"]

  draw.position = Matrix4.scale(2, 1, 1)
  local scaled = instance:drawItems(rendersFor(def))
  Assert.equal(#scaled, 1)
  Assert.deepEqual(scaled[1].modelNormal, Matrix3.modelNormal(Matrix4.scale(2, 1, 1)))
  Assert.isFalse(
    scaled[1].modelNormal[1] == 1
      and scaled[1].modelNormal[5] == 1
      and scaled[1].modelNormal[9] == 1
      and scaled[1].modelNormal[2] == 0,
    "a non-uniform scale computes a non-identity normal"
  )

  draw.position = Matrix4.multiply(Matrix4.translate(1, 2, 3), Matrix4.scale(0, 0, 0))
  local hidden = instance:drawItems(rendersFor(def))
  Assert.equal(#hidden, 1)
  Assert.deepEqual(hidden[1].modelNormal, { 1, 0, 0, 0, 1, 0, 0, 0, 1 })
end

function T.material_contract_maps_to_render_state()
  local instance = newInstance()
  local wall = instance:effectiveMaterial(0)
  Assert.equal(wall.alphaClass, "opaque")
  Assert.equal(wall.polygonAlpha, 1.0)
  -- Instance state overrides never touch the definition.
  instance.materialState[0].polygonAlpha = 16
  Assert.near(instance:effectiveMaterial(0).polygonAlpha, 16 / 31, 1e-9)
  Assert.equal(instance.definition.materials[1].baseColor.a, 255)
end

-- The resolveImage callback contract: effectiveMaterial invokes it with the
-- texture key and the material index (the sampler wrap is looked up by
-- material, never by texture path).
function T.resolve_image_receives_only_the_texture_key_and_material_index()
  local calls = {}
  local instance = ModelInstance.new(texturedDoorDefinition(), {
    resolveImage = function(...)
      calls[#calls + 1] = { ... }
    end,
  })
  local material = instance:effectiveMaterial(0)
  Assert.equal(#calls, 1, "the textured material resolves an image")
  Assert.equal(#calls[1], 2, "the resolveImage callback receives the texture key and the material index")
  Assert.equal(calls[1][1], "wall.png")
  Assert.equal(calls[1][2], 0, "the material index keys the sampler-wrap lookup")
  Assert.isNil(material.image, "the callback return value passes through")
end

-- A sampling handle unpacks onto the effective material: the bound image,
-- the exact palette, and the indexed flag ride the record so the renderer's
-- shared sampler binds indexed sources through their palette.
function T.sampling_handle_unpacks_onto_the_effective_material()
  local handle = { image = { stubImage = true }, palette = { stubPalette = true }, indexed = true }
  local instance = ModelInstance.new(texturedDoorDefinition(), {
    resolveImage = function()
      return handle
    end,
  })
  local material = instance:effectiveMaterial(0)
  Assert.equal(material.image, handle.image, "the handle's image binds")
  Assert.equal(material.palette, handle.palette, "the handle's palette binds")
  Assert.isTrue(material.indexed, "the handle's indexed flag binds")
end

-- Replacing only the resolver (same texture name) refreshes the
-- effective material and advances the draw revision: retained field pixels
-- must present the new lease, never the stale image/palette.
function T.resolver_swap_refreshes_effective_material_and_draw_revision()
  local imageA, imageB = { id = "A" }, { id = "B" }
  local instance = ModelInstance.new(texturedDoorDefinition(), {
    resolveImage = function()
      return imageA
    end,
  })
  instance:evaluatePose()
  local renders = rendersFor(instance.definition)
  local first = instance:drawItems(renders)
  Assert.equal(first[1].material.image, imageA, "the first lease binds")
  local revision = first[1].renderRevision
  instance.resolveImage = function()
    return imageB
  end
  local second = instance:drawItems(renders)
  Assert.isTrue(second[1] == first[1], "the draw record stays stable")
  Assert.equal(second[1].material.image, imageB, "the swapped resolver binds")
  Assert.isTrue(second[1].renderRevision ~= revision, "the resolver swap advances the draw revision")
end

-- ---- nitro backend contract ----

function T.nitro_backend_without_a_program_raises()
  local def = NitroModelFixture.doorDefinition()
  def.backend = { meshes = def.backend.meshes }
  local instance = ModelInstance.new(def)
  throwsCode("POSE_NITRO_NO_TRANSFORM_PROGRAM", function()
    return instance:evaluatePose()
  end)
  -- Without a pose the draw path falls back to bind placement rather than
  -- pretending to animate; the backend draw records still cover the meshes.
  local items = instance:drawItems(rendersFor(def))
  Assert.equal(#items, 1)
  Assert.equal(items[1].transform[1], 1)
end

function T.the_source_backend_key_is_rejected_at_construction()
  -- A definition spec that still carries the sourceBackend key is a
  -- stale-schema artifact: a definition is nitro by construction, and the
  -- key is rejected at the load boundary.
  throwsCode("MODEL_DEF_BAD_SOURCE_BACKEND", function()
    return ModelDefinition.new({
      key = "fixture:bad",
      sourceBackend = "nitro",
      nodes = {
        {
          index = 0,
          name = "root",
          translation = { x = 0, y = 0, z = 0 },
          rotation = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
          scale = { x = 1, y = 1, z = 1 },
        },
      },
      meshes = { { id = "m", nodeIndex = 0, materialIndex = 0, geometry = "fixtures/m.g4mesh" } },
      materials = {
        {
          id = 0,
          name = "wall",
          baseColor = { r = 255, g = 255, b = 255, a = 255 },
          alphaMode = "opaque",
          doubleSided = false,
          polygonAlpha = 31,
          texMtxMode = 0,
          texWidth = 0,
          texHeight = 0,
        },
      },
      animations = {},
      backend = { program = nil, meshes = {} },
    })
  end)
end

-- Repeated evaluation mutates owner-held records instead of rebuilding the
-- object graph: the outer draw list, the per-mesh item records, the
-- effective material records with their color arrays, and the
-- renderer-facing transform/normal arrays keep their identities while their
-- contents track the current frame. Hiding a node truncates the live list
-- without destroying records; reappearing reuses them.
function T.draw_records_keep_stable_identities_across_evaluations()
  local instance = newInstance()
  local renders = rendersFor(instance.definition)
  instance:evaluatePose()
  instance:drawItems(renders) -- warmup establishes the stable storage
  instance:play("door.open")
  instance:updateFixed()
  instance:evaluatePose()
  local first = instance:drawItems(renders)
  Assert.equal(#first, 1)
  local record = first[1]
  local material = record.material
  local diffuse = material.matDiffuse
  local ambient = material.matAmbient
  local specular = material.matSpecular
  local emission = material.matEmission
  local transform = record.transform
  local normal = record.modelNormal
  Assert.equal(#transform, 16)
  Assert.equal(#normal, 9)
  local cellBefore = transform[1]

  for _ = 1, 6 do
    instance:updateFixed()
  end
  instance:evaluatePose()
  local second = instance:drawItems(renders)
  Assert.isTrue(second == first, "the draw list is a reused live view")
  Assert.isTrue(second[1] == record, "each visible mesh maps to a stable record slot")
  Assert.isTrue(second[1].material == material, "effective material records are stable")
  Assert.isTrue(material.matDiffuse == diffuse, "material diffuse arrays are stable")
  Assert.isTrue(material.matAmbient == ambient, "material ambient arrays are stable")
  Assert.isTrue(material.matSpecular == specular, "material specular arrays are stable")
  Assert.isTrue(material.matEmission == emission, "material emission arrays are stable")
  Assert.isTrue(second[1].transform == transform, "renderer-facing transform arrays are stable")
  Assert.isTrue(second[1].modelNormal == normal, "model-normal arrays are stable")
  Assert.isFalse(transform[1] == cellBefore, "reused records carry the current frame")
  Assert.deepEqual(normal, Matrix3.modelNormal(transform), "the reused normal tracks the current transform")

  local nodeCommand = instance.definition.backend.program.commands[2]
  Assert.equal(nodeCommand.opcode, 0x02, "the door program gates its draw on a NODE command")
  nodeCommand.visible = false
  instance:evaluatePose()
  local hidden = instance:drawItems(renders)
  Assert.isTrue(hidden == first, "hiding keeps the same outer list")
  Assert.equal(#hidden, 0, "hiding a node shrinks the visible list")
  Assert.isNil(hidden[1], "surplus entries are cleared when hidden")
  nodeCommand.visible = true
  instance:evaluatePose()
  local reshown = instance:drawItems(renders)
  Assert.equal(#reshown, 1)
  Assert.isTrue(reshown[1] == record, "reappearing reuses the established record")
end

-- A two-draw program: one static mesh and one billboard mesh over the same
-- joint, sharing one material. The joint clip moves the shared transform;
-- the color clip drives the shared material registers.
local function mixedStaticBillboardDefinition(clips)
  local statState = NitroModelFixture.drawState()
  local billboardState = NitroModelFixture.drawState()
  billboardState.drawIndex = 1
  billboardState.positionSource = nil
  billboardState.transformMode = "billboard"
  return ModelDefinition.new({
    key = "fixture:mixed-billboard",
    nodes = {
      {
        index = 0,
        name = "root",
        translation = { x = 0, y = 0, z = 0 },
        rotation = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
        scale = { x = 1, y = 1, z = 1 },
      },
    },
    meshes = {
      { id = "stat", nodeIndex = 0, materialIndex = 0, geometry = "fixtures/stat.g4mesh", center = { 1, 0, 1 } },
      { id = "bb", nodeIndex = 0, materialIndex = 0, geometry = "fixtures/bb.g4mesh", center = { 0, 1, 0 } },
    },
    materials = {
      {
        id = 0,
        name = "wall",
        baseColor = { r = 255, g = 255, b = 255, a = 255 },
        alphaMode = "opaque",
        doubleSided = false,
        polygonAlpha = 31,
        texMtxMode = 0,
        texWidth = 0,
        texHeight = 0,
      },
    },
    animations = clips,
    backend = {
      program = {
        name = "mixed",
        scalingRule = 0,
        posScale = 1,
        invPosScale = 1,
        tileScale = 1 / 16,
        nodes = {
          {
            index = 0,
            matrixStackIndex = 0,
            translation = { x = 32, y = 16, z = 0 },
            rotation = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
            scale = { x = 2, y = 1, z = 1 },
            transZero = false,
            rotZero = true,
            scaleOne = false,
          },
        },
        commands = {
          { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
          { opcode = 0x02, nodeIndex = 0, visible = true },
          { opcode = 0x04, materialIndex = 0 },
          { opcode = 0x05, shapeIndex = 0 },
          { opcode = 0x07, option = 0, optionBits = 0 },
          { opcode = 0x04, materialIndex = 0 },
          { opcode = 0x05, shapeIndex = 1 },
          { opcode = 0x01 },
        },
        evpMatrices = nil,
      },
      meshes = {
        stat = statState,
        bb = billboardState,
      },
    },
  })
end

-- A color clip: constant registers with alpha fading 31 -> 0 over the frames.
local function fadeClip(frames)
  local alphaKeys = {}
  for f = 0, frames - 1 do
    alphaKeys[f + 1] = math.max(0, 31 - f)
  end
  return {
    id = "fixture:fade",
    name = "fade",
    category = "material",
    kind = "color",
    frameCount = frames,
    tracks = { { target = "wall", targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBMA" },
    compiled = {
      targets = {
        {
          index = 0,
          name = "wall",
          channels = {
            diffuse = { source = "constant", value = 0x7FFF },
            ambient = { source = "constant", value = 0x4210 },
            specular = { source = "constant", value = 0x0000 },
            emission = { source = "constant", value = 0x001F },
            alpha = { source = "curve", rate = 1, limit = frames - 1, isAlpha = true, keys = alphaKeys },
          },
        },
      },
    },
  }
end

-- Reused record slots must reset every optional field each evaluation: the
-- static slot carries no billboard residue, the billboard slot matches the
-- reference component extraction, and stopping the color clip restores the
-- base material registers instead of retaining animated values.
function T.reused_slots_reset_stale_billboard_and_material_state()
  local instance = ModelInstance.new(mixedStaticBillboardDefinition({ NitroModelFixture.doorOpenClip(), fadeClip(8) }))
  local renders = { stat = {}, bb = {} }
  instance:evaluatePose()
  local warmed = instance:drawItems(renders) -- warmup establishes the stable storage
  local bindCell = warmed[1].transform[1]
  -- The bind pose is rotation-free, so snapshot its billboard components
  -- now: later evaluations overwrite the same live records.
  local bindCenter = { warmed[2].billboardCenter[1], warmed[2].billboardCenter[2], warmed[2].billboardCenter[3] }
  local bindScale = { warmed[2].billboardScale[1], warmed[2].billboardScale[2], warmed[2].billboardScale[3] }
  Assert.deepEqual(bindCenter, { 2, 1, 0 }, "the bind base carries the joint translation in tiles")
  Assert.deepEqual(bindScale, { 2, 1, 1 }, "the bind base carries the joint scale")
  instance:play("DoorOpen")
  instance:play("fade")
  for _ = 1, 3 do
    instance:updateFixed()
  end
  instance:evaluatePose()
  local items = instance:drawItems(renders)
  Assert.isTrue(items == warmed, "evaluation reuses the warmed live list")
  Assert.equal(#items, 2)
  local stat, bb = items[1], items[2]

  Assert.isNil(stat.billboardBase, "the static slot carries no billboard base")
  Assert.isNil(stat.billboardCenter, "the static slot carries no billboard center")
  Assert.isNil(stat.billboardScale, "the static slot carries no billboard scale")
  Assert.deepEqual(stat.modelNormal, Matrix3.modelNormal(stat.transform), "the static normal tracks its transform")
  Assert.isFalse(stat.transform[1] == bindCell, "the joint clip moves the shared transform")

  local refCenter, refScale = BillboardTransform.components(bb.billboardBase)
  Assert.deepEqual(bb.billboardCenter, refCenter, "the billboard center matches the reference extraction")
  Assert.deepEqual(bb.billboardScale, refScale, "the billboard scale matches the reference extraction")
  Assert.deepEqual(refCenter, { 2, 1, 0 }, "the captured base carries the joint translation in tiles")
  Assert.deepEqual(bb.modelNormal, { 1, 0, 0, 0, 1, 0, 0, 0, 1 }, "billboard draws keep the identity normal")

  Assert.isTrue(stat.material.colorsAnimated, "the color clip drives the shared material")
  Assert.isTrue(math.abs(stat.material.matAmbient[1] - 1) > 0.1, "the color clip drives the ambient register")
  Assert.isTrue(stat.material.polygonAlpha < 1.0, "the color clip fades the polygon alpha")

  instance:stop("fade")
  instance:evaluatePose()
  local reset = instance:drawItems(renders)
  Assert.isTrue(reset == items, "the material reset reuses the same live list")
  Assert.isFalse(reset[1].material.colorsAnimated, "stopping the clip clears the animation marker")
  Assert.deepEqual(reset[1].material.matDiffuse, { 1, 1, 1 }, "diffuse returns to the base register")
  Assert.deepEqual(reset[1].material.matAmbient, { 1, 1, 1 }, "ambient returns to the base register")
  Assert.near(reset[1].material.polygonAlpha, 1.0, 1e-9, "polygon alpha returns to the base value")
  Assert.isNil(reset[1].billboardCenter, "the static slot still carries no billboard state")
  local resetCenter, resetScale = BillboardTransform.components(reset[2].billboardBase)
  Assert.deepEqual(reset[2].billboardCenter, resetCenter, "the billboard center survives the material reset")
  Assert.deepEqual(reset[2].billboardScale, resetScale, "the billboard scale survives the material reset")
end

-- Polygon alpha zero is the source animations' hidden state (unrevealed
-- rings, particles). The instance publishes no draw for it instead of the
-- wireframe edges the GX renderer would outline.
function T.polygon_alpha_zero_publishes_no_draw()
  local instance = ModelInstance.new(mixedStaticBillboardDefinition({ fadeClip(32) }))
  local renders = { stat = {}, bb = {} }
  instance:play("fade")
  instance:evaluatePose()
  Assert.equal(#instance:drawItems(renders), 2, "the opaque start publishes both draws")
  for _ = 1, 31 do
    instance:updateFixed()
  end
  instance:evaluatePose()
  Assert.equal(#instance:drawItems(renders), 0, "the faded-out material publishes no draw")
  instance:stop("fade")
  instance:evaluatePose()
  Assert.equal(#instance:drawItems(renders), 2, "stopping the clip restores the draws")
end

-- The draw mapping is admitted at construction: a definition mesh without
-- Backend coverage and stamped centers are verified once per slot on first
-- draw instead of per mesh per frame, so construction admits definitions
-- whose meshes no draw ever touches; a drawn mesh without coverage still
-- fails with the same named errors, and a complete definition draws from
-- the admitted mapping.
function T.construction_admits_mesh_backend_records_and_centers()
  local noRecord = NitroModelFixture.doorDefinition()
  noRecord.backend.meshes["draw0.seg0"] = nil
  local instanceNoRecord = ModelInstance.new(noRecord)
  instanceNoRecord:evaluatePose()
  local okRecord, errRecord = pcall(instanceNoRecord.drawItems, instanceNoRecord, rendersFor(noRecord))
  Assert.isFalse(okRecord, "a drawn mesh without backend coverage fails on first draw")
  Assert.isTrue(
    string.find(tostring(errRecord), "backend mesh record missing", 1, true) ~= nil,
    "the first-draw failure names the missing backend record"
  )

  local noCenter = NitroModelFixture.doorDefinition()
  noCenter.meshes[1].center = nil
  local instanceNoCenter = ModelInstance.new(noCenter)
  instanceNoCenter:evaluatePose()
  local okCenter, errCenter = pcall(instanceNoCenter.drawItems, instanceNoCenter, rendersFor(noCenter))
  Assert.isFalse(okCenter, "a drawn mesh without a stamped center fails on first draw")
  Assert.isTrue(
    string.find(tostring(errCenter), "no stamped model-space center", 1, true) ~= nil,
    "the first-draw failure names the missing center"
  )

  local instance = newInstance()
  instance:evaluatePose()
  local items = instance:drawItems(rendersFor(instance.definition))
  Assert.equal(#items, 1, "the admitted definition still draws")
  Assert.deepEqual(items[1].center, { 1, 0, 1 }, "the admitted center reaches the item")
end

-- Joint and material evaluation are independent channels: a joint-only
-- advance moves the pose while the material record keeps its identity and
-- values, and a material-only advance recolors while the pose holds still.
-- Each draw record carries a content revision that advances exactly when
-- that draw's rendered values can change.
function T.joint_and_material_channels_stay_independent()
  local clips = { NitroModelFixture.doorOpenClip(), fadeClip(8) }
  local jointOnly = ModelInstance.new(mixedStaticBillboardDefinition(clips))
  local renders = { stat = {}, bb = {} }
  jointOnly:play("DoorOpen")
  jointOnly:evaluatePose()
  local items = jointOnly:drawItems(renders)
  local material = items[1].material
  Assert.notNil(items[1].renderRevision, "each draw record carries a content revision")
  local revision = items[1].renderRevision
  local diffuse = { material.matDiffuse[1], material.matDiffuse[2], material.matDiffuse[3] }
  local transformBefore = {}
  for i = 1, 16 do
    transformBefore[i] = items[1].transform[i]
  end
  jointOnly:updateFixed()
  jointOnly:evaluatePose()
  local moved = jointOnly:drawItems(renders)
  Assert.isTrue(moved[1] == items[1], "the joint advance reuses the stable draw slot")
  Assert.isTrue(moved[1].material == material, "the joint advance reuses the stable material record")
  Assert.deepEqual(
    { material.matDiffuse[1], material.matDiffuse[2], material.matDiffuse[3] },
    diffuse,
    "a joint-only advance leaves the material colors untouched"
  )
  local poseChanged = false
  for i = 1, 16 do
    if math.abs(moved[1].transform[i] - transformBefore[i]) > 1e-9 then
      poseChanged = true
    end
  end
  Assert.isTrue(poseChanged, "the joint advance moves the pose")
  Assert.isFalse(moved[1].renderRevision == revision, "the moved draw advances its content revision")

  local materialOnly = ModelInstance.new(mixedStaticBillboardDefinition(clips))
  local renders2 = { stat = {}, bb = {} }
  materialOnly:play("fade")
  materialOnly:evaluatePose()
  local still = materialOnly:drawItems(renders2)
  local stillRevision = still[1].renderRevision
  local stillTransform = {}
  for i = 1, 16 do
    stillTransform[i] = still[1].transform[i]
  end
  materialOnly:updateFixed()
  materialOnly:evaluatePose()
  local recolored = materialOnly:drawItems(renders2)
  for i = 1, 16 do
    Assert.near(recolored[1].transform[i], stillTransform[i], 1e-9, "a material-only advance holds the pose")
  end
  Assert.isTrue(recolored[1].material.colorsAnimated, "the color clip drives the shared material")
  Assert.isFalse(recolored[1].renderRevision == stillRevision, "the recolored draw advances its content revision")
end

-- Animated draws keep reference normals over successive frames: the static
-- draw tracks its composed transform while the billboard draw keeps the
-- identity normal, and hidden-geometry policy is unchanged.
function T.animated_draws_keep_reference_normals_across_frames()
  local instance = ModelInstance.new(mixedStaticBillboardDefinition({ NitroModelFixture.doorOpenClip() }))
  local renders = { stat = {}, bb = {} }
  instance:evaluatePose()
  instance:drawItems(renders)
  instance:play("DoorOpen")
  for frame = 1, 4 do
    instance:updateFixed()
    instance:evaluatePose()
    local items = instance:drawItems(renders)
    Assert.equal(#items, 2, "frame " .. frame .. " publishes both draws")
    Assert.deepEqual(
      items[1].modelNormal,
      Matrix3.modelNormal(items[1].transform),
      "frame " .. frame .. " static normal tracks its transform"
    )
    Assert.deepEqual(
      items[2].modelNormal,
      { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
      "frame " .. frame .. " billboard normal stays identity"
    )
  end
end

return { tests = T }
