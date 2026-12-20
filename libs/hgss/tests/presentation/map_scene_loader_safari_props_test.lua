-- Saved-object prop lane of the map scene loader: placed props
-- enroll their compiled descriptors at cell build, instance as
-- real scene props (static draws and animated ModelInstances) at
-- the placement transform, advance through the scene tick, and
-- leave the lane on replacement and removal.

local Assert = require("tests.support.Assert")
local FakeCache = require("tests.support.FakeCache")
local LuaWriter = require("libs.codec.src.LuaWriter")
local MeshWriter = require("libs.assets.src.model.MeshWriter")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local MapSceneLoader = require("libs.hgss.src.presentation.MapSceneLoader")
local ScenePreparationFixture = require("tests.support.ScenePreparationFixture")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local CollisionGridAsset = require("libs.assets.src.field.CollisionGridAsset")

local T = {}

local function quad()
  local function v(x, z)
    return {
      x = x,
      y = 0,
      z = z,
      u = 0,
      v = 0,
      nx = 0,
      ny = 1,
      nz = 0,
      r = 255,
      g = 255,
      b = 255,
      a = 255,
      colorSource = 0,
    }
  end
  return { vertices = { v(0, 0), v(1, 0), v(1, 1), v(0, 1) }, indices = { 0, 1, 2, 0, 2, 3 } }
end

local function identity9()
  return { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
end

local function material()
  return {
    id = 0,
    name = "prop",
    baseColor = { r = 255, g = 255, b = 255, a = 255 },
    alphaMode = "opaque",
    polygonMode = "modulation",
    doubleSided = false,
    polygonAlpha = 31,
    texMtxMode = 0,
    texWidth = 0,
    texHeight = 0,
    wrap = { x = "clamp", y = "clamp" },
    flip = { x = false, y = false },
  }
end

local function batch(geometry)
  return {
    geometry = geometry,
    polygonAlpha = 31,
    alphaClass = "opaque",
    material = 0,
    cullMode = "back",
    polygonMode = "modulation",
    polygonId = 0,
    translucentDepthWrite = false,
    depthEqual = false,
    lightMask = 5,
  }
end

local function staticDescriptor(key, geometry)
  local b = batch(geometry)
  b.material = "0"
  return {
    schema = ModelAsset.SCHEMA,
    key = key,
    memberId = 1,
    kind = "static",
    batches = { b },
    materials = { material() },
  }
end

local function swingClip(id, name)
  local rotData = {}
  for i = 0, 7 do
    rotData[i + 1] = { control = 0x0024, a = 4096 - i * 256, b = i * 256 }
  end
  local keys = {}
  for i = 0, 7 do
    keys[i + 1] = 0x8000 + i
  end
  return {
    id = id,
    name = name,
    category = "joint",
    kind = "trs",
    frameCount = 8,
    tracks = { { target = 0, targetIndex = 0 } },
    semanticNames = {},
    ambientLoop = true,
    source = { type = "nitro", format = "NSBCA", archive = "build_anim", memberId = 1 },
    compiled = {
      anmFlags = 0,
      rotData = rotData,
      pivotData = {},
      targets = {
        {
          nodeIndex = 0,
          channels = {
            trans = { x = { source = "model" }, y = { source = "model" }, z = { source = "model" } },
            rot = { source = "curve", rate = 1, limit = 8, storage = "fx16", keys = keys },
            scale = { x = { source = "model" }, y = { source = "model" }, z = { source = "model" } },
          },
        },
      },
    },
  }
end

local function dynamicDescriptor(key, geometry)
  local b = batch(geometry)
  b.id = "draw0.seg0"
  b.drawIndex = 0
  b.segmentIndex = 0
  b.nodeIndex = 0
  b.materialIndex = 0
  b.transformMode = "static"
  b.positionSource = "draw"
  return {
    schema = ModelAsset.SCHEMA,
    key = key,
    memberId = 2,
    kind = "nitro-dynamic",
    dynamic = {
      nodes = {
        {
          index = 0,
          matrixStackIndex = 0,
          translation = { x = 0, y = 0, z = 0 },
          rotation = identity9(),
          scale = { x = 1, y = 1, z = 1 },
          transZero = true,
          rotZero = true,
          scaleOne = true,
        },
      },
      transformProgram = {
        name = "wk_prop",
        scalingRule = 0,
        posScale = 1,
        invPosScale = 1,
        tileScale = 1 / 16,
        nodes = {
          {
            index = 0,
            matrixStackIndex = 0,
            translation = { x = 0, y = 0, z = 0 },
            rotation = identity9(),
            scale = { x = 1, y = 1, z = 1 },
            transZero = true,
            rotZero = true,
            scaleOne = true,
          },
        },
        commands = {
          { opcode = 0x06, nodeIndex = 0, parentIndex = 0, flags = 0 },
          { opcode = 0x02, nodeIndex = 0, visible = true },
          { opcode = 0x04, materialIndex = 0 },
          { opcode = 0x05, shapeIndex = 0 },
          { opcode = 0x01 },
        },
        evpMatrices = nil,
      },
      batches = { b },
    },
    materials = { material() },
    animations = { swingClip(key .. ".anim", "prop_swing") },
  }
end

local function placement(x, y, z)
  return { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1 }
end

---@param customize (fun(descriptors: table<string, unknown>, opts: table<string, unknown>))? adjusts load options
local function loadCellRuntime(customize)
  local backend = FakeCache.new()
  local staticDesc = staticDescriptor("saf_test_static", "assets/generated/maps/geometry/saf-static.g4mesh")
  local dynamicDesc = dynamicDescriptor("saf_test_dyn", "assets/generated/maps/geometry/saf-dyn.g4mesh")
  local newDesc = staticDescriptor("saf_test_new", "assets/generated/maps/geometry/saf-new.g4mesh")
  backend:write(staticDesc.batches[1].geometry, MeshWriter.encode(quad()))
  backend:write(dynamicDesc.dynamic.batches[1].geometry, MeshWriter.encode(quad()))
  backend:write(newDesc.batches[1].geometry, MeshWriter.encode(quad()))
  local cells = {}
  for index = 1, 32 * 32 do
    cells[index] = { behavior = 0, terrainResponseId = 0, blocked = false }
  end
  backend:write("test/safari-cell.g4collision", CollisionGridAsset.encode({ width = 32, height = 32, cells = cells }))
  local references = {}
  local cache = {
    read = function(_, path)
      return backend:read(path)
    end,
    loadLua = function(_, path)
      local data = assert(backend:read(path), "missing cache file " .. path)
      local chunk = assert(loadstring(data, path))
      setfenv(chunk, {})
      local ok, result = pcall(chunk)
      assert(ok, result)
      return result
    end,
    resolveAsset = function(_, path)
      local payload = backend:read(path)
      if type(payload) ~= "string" then
        return nil
      end
      local reference = references[path]
      if reference == nil then
        reference = {
          path = path,
          sourceId = "base:safari-props-test",
          contentId = "safari-props-test\0" .. path,
          size = #payload,
          data = assert(love.data.newByteData(payload)),
        }
        references[path] = reference
      end
      return reference
    end,
    acquireSource = function(reference)
      local lease = { value = assert(reference).data }
      function lease:release()
        self.value = nil
      end
      return lease
    end,
  }
  local assetPreparation, decoded = ScenePreparationFixture.new(cache)
  local cell = {
    mapHeaderId = 61,
    batches = {},
    materials = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
    collision = { file = "test/safari-cell.g4collision" },
  }
  local opts = {
    acquireSource = cache.acquireSource,
    assetPreparation = assetPreparation,
    decoded = decoded,
    extraModelDescriptors = {
      saf_test_static = staticDesc,
      saf_test_dyn = dynamicDesc,
    },
    safariProps = {
      { modelKey = "saf_test_static", transform = placement(-3, 1, 4) },
      { modelKey = "saf_test_dyn", transform = placement(5, 2, -2) },
    },
  }
  if customize ~= nil then
    customize({ static = staticDesc, dyn = dynamicDesc, new = newDesc }, opts)
  end
  local runtime = MapSceneLoader.loadCell(cache, cell, opts)
  return runtime
end

-- First placement in an empty area: the cell realized nothing at
-- build (no placed descriptors), yet a catalog model it never
-- placed enrolls from the immutable manifest catalog -- never
-- through the ordinary per-key map descriptor path, which has no
-- file for a safari model. A key absent from the catalog fails
-- loudly with the catalog named, and retiring an enrollment
-- releases it whole so the model can enroll again.
function T.catalog_only_model_enrolls_cooperatively_for_first_placement()
  local runtime = loadCellRuntime(function(descriptors, opts)
    opts.extraModelDescriptors = {}
    opts.safariProps = {}
    opts.safariModelDescriptors = {
      saf_test_static = descriptors.static,
      saf_test_dyn = descriptors.dyn,
      saf_test_new = descriptors.new,
    }
  end)
  Assert.equal(#runtime.safariPropDraws, 0, "the empty area starts with no props")
  Assert.isFalse(runtime:safariModelEnrolled("saf_test_new"), "the never-placed model is not realized at build")
  Assert.isTrue(runtime:tryEnrollSafariModel("saf_test_new"), "the catalog model enrolls when polled")
  Assert.isTrue(runtime:safariModelEnrolled("saf_test_new"), "the enrolled model is resident after the poll")

  runtime:replaceSafariProps({ { modelKey = "saf_test_new", transform = placement(1, 0, 1) } })
  Assert.equal(#runtime.safariPropDraws, 1, "the first placement draws the catalog-only model")
  Assert.equal(runtime.safariPropDraws[1].modelKey, "saf_test_new", "the draw carries the placed model key")

  runtime:replaceSafariProps({})
  Assert.equal(#runtime.safariPropDraws, 0, "removal clears the catalog-only model")
  runtime:replaceSafariProps({ { modelKey = "saf_test_static", transform = placement(2, 0, 2) } })
  Assert.equal(runtime.safariPropDraws[1].modelKey, "saf_test_static", "a second, different catalog model places too")
  runtime:release()
end

function T.catalog_retirement_releases_enrollment_and_missing_keys_fail_loudly()
  local runtime = loadCellRuntime(function(descriptors, opts)
    opts.extraModelDescriptors = {}
    opts.safariProps = {}
    opts.safariModelDescriptors = { saf_test_new = descriptors.new }
  end)
  Assert.isTrue(runtime:tryEnrollSafariModel("saf_test_new"), "the catalog model enrolls")
  runtime:retireSafariEnrollments()
  Assert.isFalse(runtime:safariModelEnrolled("saf_test_new"), "retirement evicts the uncommitted enrollment")
  Assert.isTrue(runtime:tryEnrollSafariModel("saf_test_new"), "a retired model re-enrolls on demand")
  runtime:commitSafariEnrollments()

  local err = Assert.throws(function()
    return runtime:tryEnrollSafariModel("saf_not_in_catalog")
  end)
  Assert.isTrue(
    tostring(err):find("missing from the catalog", 1, true) ~= nil,
    "a key absent from the safari catalog fails naming the catalog, got: " .. tostring(err)
  )
  local prepareErr = Assert.throws(function()
    return runtime:prepareSafariProps({ { modelKey = "saf_not_in_catalog", transform = placement(0, 0, 0) } })
  end)
  Assert.isTrue(
    tostring(prepareErr):find("missing from the catalog", 1, true) ~= nil,
    "lane preparation of an absent key fails naming the catalog, got: " .. tostring(prepareErr)
  )
  Assert.isTrue(
    runtime:safariModelEnrolled("saf_test_new"),
    "the committed enrollment survives a failed neighboring preparation"
  )
  runtime:release()
end

function T.placed_props_become_real_scene_instances_at_their_transform()
  local runtime = loadCellRuntime()
  Assert.equal(#runtime.safariPropDraws, 2, "one draw per placed prop at load")
  local byKey = {}
  for _, item in ipairs(runtime.safariPropDraws) do
    byKey[item.modelKey] = item
  end
  Assert.notNil(byKey.saf_test_static, "the static prop draws under its model key")
  Assert.deepEqual(
    { byKey.saf_test_static.transform[13], byKey.saf_test_static.transform[14], byKey.saf_test_static.transform[15] },
    { -3, 1, 4 },
    "the static prop sits at its placement transform"
  )
  Assert.notNil(byKey.saf_test_dyn, "the animated prop draws under its model key")
  Assert.equal(#runtime.safariInstances, 1, "the animated prop owns one scene ModelInstance")
  Assert.equal(
    runtime.safariInstances[1].definition.key,
    "saf_test_dyn",
    "the scene instance carries the placed model identity"
  )
  Assert.deepEqual(
    {
      runtime.safariInstances[1].transform[13],
      runtime.safariInstances[1].transform[14],
      runtime.safariInstances[1].transform[15],
    },
    { 5, 2, -2 },
    "the scene instance carries the placement transform"
  )
  runtime:release()
end

function T.prop_animation_advances_through_the_scene_tick()
  local runtime = loadCellRuntime()
  local instance = runtime.safariInstances[1]
  local attachments = instance.animationState:attachments("joint")
  Assert.equal(#attachments, 1, "the animated prop plays its clip")
  local before = attachments[1].player.frameFx
  runtime:updateAnimated()
  Assert.isTrue(attachments[1].player.frameFx > before, "the scene tick advances the prop animation")
  Assert.equal(#runtime.safariPropDraws, 2, "the lane still draws both props after the tick")
  runtime:release()
end

-- A candidate that fails preparation (here: an unenrollable model)
-- leaves the committed lane byte-identical: same draw tables, same
-- instances, same revisions. Adoption is the first mutation point.
function T.failed_lane_preparation_keeps_the_committed_generation_whole()
  local runtime = loadCellRuntime()
  local drawsBefore = {}
  for index, item in ipairs(runtime.safariPropDraws) do
    drawsBefore[index] = item
  end
  local instanceBefore = runtime.safariInstances[1]
  local membershipBefore = runtime.membershipRevision
  local renderBefore = runtime.renderRevision
  Assert.throws(function()
    return runtime:prepareSafariProps({ { modelKey = "saf_missing_model", transform = placement(0, 0, 0) } })
  end)
  Assert.equal(#runtime.safariPropDraws, #drawsBefore, "the committed draws keep their count after a failed preparation")
  for index, item in ipairs(runtime.safariPropDraws) do
    Assert.equal(item, drawsBefore[index], "committed draw identities survive a failed preparation")
  end
  Assert.equal(runtime.safariInstances[1], instanceBefore, "the committed instance survives a failed preparation")
  Assert.equal(runtime.membershipRevision, membershipBefore, "no membership revision publishes on failure")
  Assert.equal(runtime.renderRevision, renderBefore, "no render revision publishes on failure")
  runtime:release()
end

-- A failure during candidate draw evaluation (after instances are
-- built) still leaves the committed generation whole: preparation
-- evaluates candidate instances only, adoption swaps contents.
function T.failed_candidate_evaluation_keeps_the_committed_lane()
  local runtime = loadCellRuntime()
  local drawsBefore = {}
  for index, item in ipairs(runtime.safariPropDraws) do
    drawsBefore[index] = item
  end
  local instanceBefore = runtime.safariInstances[1]
  local membershipBefore = runtime.membershipRevision
  -- Inject the evaluation failure at the instance seam: candidate
  -- evaluation raises while the committed instance is never
  -- evaluated (its pose sampling is not part of preparation).
  local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
  local originalEvaluate = ModelInstance.evaluatePose
  ModelInstance.evaluatePose = function()
    error("injected candidate pose failure", 0)
  end
  local preparedOk = pcall(function()
    return runtime:prepareSafariProps({ { modelKey = "saf_test_dyn", transform = placement(1, 1, 1) } })
  end)
  ModelInstance.evaluatePose = originalEvaluate
  Assert.isFalse(preparedOk, "the injected evaluation failure refuses preparation")
  Assert.equal(runtime.safariInstances[1], instanceBefore, "the committed instance survives failed evaluation")
  for index, item in ipairs(runtime.safariPropDraws) do
    Assert.equal(item, drawsBefore[index], "committed draw identities survive failed evaluation")
  end
  Assert.equal(runtime.membershipRevision, membershipBefore, "no membership revision publishes on failed evaluation")
  -- And a healthy candidate still prepares and adopts cleanly.
  local candidate = runtime:prepareSafariProps({ { modelKey = "saf_test_static", transform = placement(2, 0, 2) } })
  candidate.adopt()
  Assert.equal(#runtime.safariPropDraws, 1, "adoption publishes exactly the candidate draws")
  Assert.equal(runtime.safariPropDraws[1].modelKey, "saf_test_static")
  runtime:release()
end

function T.removal_clears_the_lane_and_placement_restores_it()
  local runtime = loadCellRuntime()
  runtime:replaceSafariProps({})
  Assert.equal(#runtime.safariPropDraws, 0, "removal empties the prop lane")
  Assert.equal(#runtime.safariInstances, 0, "removal drops the scene instance")
  local membership = runtime.membershipRevision
  runtime:replaceSafariProps({ { modelKey = "saf_test_static", transform = placement(1, 0, 1) } })
  Assert.equal(#runtime.safariPropDraws, 1, "placement restores the removed prop lane")
  Assert.equal(runtime.safariPropDraws[1].modelKey, "saf_test_static")
  Assert.isTrue(runtime.membershipRevision > membership, "lane replacement advances the scene membership revision")
  runtime:release()
end


-- Mixed static and animated placements keep their stored objects-array
-- draw order at build and on every later tick, never partitioning every
-- static prop ahead of every animated one.
function T.mixed_static_and_animated_props_keep_placement_order()
  local runtime = loadCellRuntime(function(_, opts)
    opts.safariProps = {
      { modelKey = "saf_test_dyn", transform = placement(5, 2, -2) },
      { modelKey = "saf_test_static", transform = placement(-3, 1, 4) },
    }
  end)
  Assert.equal(#runtime.safariPropDraws, 2, "the mixed lane publishes both props")
  Assert.deepEqual(
    { runtime.safariPropDraws[1].modelKey, runtime.safariPropDraws[2].modelKey },
    { "saf_test_dyn", "saf_test_static" },
    "initial draws follow the placement order across model kinds"
  )
  runtime:updateAnimated()
  Assert.deepEqual(
    { runtime.safariPropDraws[1].modelKey, runtime.safariPropDraws[2].modelKey },
    { "saf_test_dyn", "saf_test_static" },
    "the animation refresh keeps the stored placement order"
  )
  runtime:replaceSafariProps({
    { modelKey = "saf_test_static", transform = placement(-3, 1, 4) },
    { modelKey = "saf_test_dyn", transform = placement(5, 2, -2) },
  })
  Assert.deepEqual(
    { runtime.safariPropDraws[1].modelKey, runtime.safariPropDraws[2].modelKey },
    { "saf_test_static", "saf_test_dyn" },
    "a replacement lane follows its new placement order"
  )
  runtime:updateAnimated()
  Assert.deepEqual(
    { runtime.safariPropDraws[1].modelKey, runtime.safariPropDraws[2].modelKey },
    { "saf_test_static", "saf_test_dyn" },
    "the refresh keeps the replacement order too"
  )
  runtime:release()
end

return { tests = T }
