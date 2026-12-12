-- Safari preview model realization seam: handles realize nothing
-- eagerly, each selection stages its own generation pool, and
-- realize()/tryRealize() acquire that generation's meshes and every
-- material texture (including variants); instantiate() resolves
-- held pool images only (never acquires) with fresh playback state;
-- preview-static models bind-pose. Superseding, cancelling, or
-- retiring a generation releases its pool whole: mesh-group sharing
-- is keyed by the pool's canonical asset identity, so two distinct
-- native geometry reference tables denoting the same bank draw share
-- one physical mesh that survives until its last generation
-- releases, and texture leases return to the session image owner.
-- Most tests stub the GPU pool with a faithful group/lease fake
-- because the generation ownership above it is the seam under test;
-- one composition test at the end runs the same vectors against the
-- real GpuAssetPool (only its physical mesh, worker-queue, and
-- session-image boundaries faked) so group borrowing, canonical
-- keying, ticket cancellation, and lease release are witnessed at
-- the production seam, not against a reimplemented pool.

local Assert = require("tests.support.Assert")
local ModelAsset = require("libs.assets.src.model.ModelAsset")

local T = {}

local MODULE = "libs.hgss.src.presentation.SafariObjectModels"
local POOL = "libs.hgss.src.presentation.GpuAssetPool"
local DEFINITION = "libs.hgss.src.presentation.ModelDefinition"
local INSTANCE = "libs.hgss.src.presentation.ModelInstance"
local DESCRIPTOR = "libs.hgss.src.presentation.SceneDescriptor"

---@return table pool factory, table counters
local function fakePoolFactory()
  local counters = {
    pools = 0,
    poolReleases = 0,
    meshFor = 0,
    sharedImage = {},
    heldImage = 0,
    failMesh = false,
    tryMeshPending = false,
    tryImagePending = false,
    slowTexture = nil,
    prefetchGeometry = {},
    prefetchShared = {},
  }
  local function newPool(_, opts)
    counters.pools = counters.pools + 1
    local group = assert(opts.meshGroup, "generation pools share the handle mesh group")
    local owner = assert(opts.imageAssets, "generation pools borrow the session image owner")
    owner.activeLeases = owner.activeLeases or 0
    local pool = { _cache = {}, _leases = {}, _released = false }
    local function acquireMesh(geometry)
      local key = ModelAsset.assetIdentity(geometry)
      local mesh = pool._cache[key]
      if mesh == nil then
        local record = group.entries[key]
        if record ~= nil then
          record.owners = record.owners + 1
          mesh = record.mesh
        else
          mesh = { key = key, releases = 0 }
          group.entries[key] = { mesh = mesh, owners = 1 }
        end
        pool._cache[key] = mesh
      end
      return { mesh = mesh, center = { 0, 0, 0 }, bounds = {} }
    end
    local function acquireImage(path)
      counters.sharedImage[#counters.sharedImage + 1] = path
      pool._leases[#pool._leases + 1] = path
      owner.activeLeases = owner.activeLeases + 1
      return { image = "image:" .. tostring(path) }
    end
    function pool:meshFor(geometry)
      counters.meshFor = counters.meshFor + 1
      if counters.failMesh then
        error("injected mesh failure", 0)
      end
      return acquireMesh(geometry)
    end
    function pool:tryMeshFor(geometry)
      if counters.tryMeshPending then
        return nil
      end
      if counters.failMesh then
        error("injected mesh failure", 0)
      end
      counters.meshFor = counters.meshFor + 1
      return acquireMesh(geometry)
    end
    function pool:prefetchGeometry(geometry)
      counters.prefetchGeometry[#counters.prefetchGeometry + 1] = geometry
    end
    function pool:prefetchShared(path, _, _)
      counters.prefetchShared[#counters.prefetchShared + 1] = path
    end
    function pool:sharedImage(path, _, _)
      return acquireImage(path)
    end
    function pool:trySharedImage(path, _, _)
      if counters.tryImagePending and (counters.slowTexture == nil or path == counters.slowTexture) then
        return nil
      end
      return acquireImage(path)
    end
    function pool:heldImage(path, _, _)
      counters.heldImage = counters.heldImage + 1
      return { image = "held:" .. tostring(path) }
    end
    function pool:admit(fn)
      return fn()
    end
    function pool:release()
      if pool._released then
        return
      end
      pool._released = true
      counters.poolReleases = counters.poolReleases + 1
      for key, mesh in pairs(pool._cache) do
        local record = assert(group.entries[key], "a cached mesh stays registered in the group")
        Assert.equal(record.mesh, mesh, "the group record is the cached mesh")
        record.owners = record.owners - 1
        if record.owners == 0 then
          group.entries[key] = nil
          mesh.releases = mesh.releases + 1
        end
      end
      pool._cache = {}
      owner.activeLeases = owner.activeLeases - #pool._leases
      pool._leases = {}
    end
    return pool
  end
  return newPool, counters
end

-- Loads the module against stubbed pool/definition/instance seams.
-- Returns the module, its counters, a restore function, and the
-- session image owner fake.
local function loadWithStubs(failMesh)
  local newPool, counters = fakePoolFactory()
  counters.failMesh = failMesh == true
  local imageOwner = {}
  local saved = {
    [POOL] = package.loaded[POOL],
    [DEFINITION] = package.loaded[DEFINITION],
    [INSTANCE] = package.loaded[INSTANCE],
    [DESCRIPTOR] = package.loaded[DESCRIPTOR],
    [MODULE] = package.loaded[MODULE],
  }
  package.loaded[POOL] = { new = newPool }
  package.loaded[DEFINITION] = {
    fromNitroDescriptor = function(descriptor, opts)
      return {
        key = opts.key,
        meshes = { { id = "mesh1", geometry = descriptor.geometry or "geo/" .. opts.key } },
        animations = { { id = "clip1" } },
        materials = descriptor.materials,
      }
    end,
  }
  package.loaded[INSTANCE] = {
    new = function(definition, opts)
      opts.resolveImage("tex/base", "mat1")
      local instance = { definition = definition, resolveImage = opts.resolveImage, played = {} }
      function instance:play(clipId, playOpts)
        self.played[#self.played + 1] = { id = clipId, loopMode = playOpts.loopMode }
      end
      return instance
    end,
  }
  package.loaded[DESCRIPTOR] = {
    materials = function(list)
      local byId = {}
      for _, record in ipairs(list or {}) do
        byId[record.id] = record
      end
      return byId
    end,
    wrap = function()
      return { x = "clamp_to_edge", y = "clamp_to_edge" }
    end,
    wrapByMaterial = function()
      return { mat1 = { x = "clamp_to_edge", y = "clamp_to_edge" }, mat2 = { x = "clamp_to_edge", y = "clamp_to_edge" } }
    end,
  }
  package.loaded[MODULE] = nil
  local mod = require(MODULE)
  local function restore()
    for key, value in pairs(saved) do
      package.loaded[key] = value
    end
  end
  return mod, counters, restore, imageOwner
end

local function dynamicDescriptor(previewStatic, geometry)
  local descriptor = {
    key = "saf_test",
    kind = "nitro-dynamic",
    geometry = geometry,
    materials = {
      { id = "mat1", texture = "tex/base", variants = { { texture = "tex/variant" } } },
    },
  }
  if previewStatic then
    descriptor.previewStatic = true
  end
  return descriptor
end

---@param handle table
---@return string? committedKey
local function committedKey(handle)
  local committed = handle._committed
  return committed ~= nil and committed.key or nil
end

function T.handle_realizes_nothing_eagerly()
  local mod, counters, restore = loadWithStubs(false)
  mod.newHandle({ loadLua = function() end }, {}, { models = { saf_test = dynamicDescriptor(false) } })
  Assert.equal(counters.pools, 0, "handle construction creates no generation pool")
  Assert.equal(counters.meshFor, 0, "handle construction realizes no meshes")
  Assert.equal(#counters.sharedImage, 0, "handle construction borrows no textures")
  restore()
end

function T.realize_acquires_once_and_instantiate_never_acquires()
  local mod, counters, restore, imageOwner = loadWithStubs(false)
  local handle = mod.newHandle(
    { loadLua = function() end },
    imageOwner,
    { models = { saf_test = dynamicDescriptor(false) } }
  )
  mod.realize(handle, "saf_test")
  Assert.equal(counters.meshFor, 1, "realize builds the model's one mesh")
  Assert.deepEqual(counters.sharedImage, { "tex/base", "tex/variant" }, "realize acquires base and variant textures")
  Assert.equal(counters.pools, 1, "realize staged exactly one generation pool")
  counters.sharedImage = {}
  local realization = mod.instantiate(handle, "saf_test")
  Assert.equal(#counters.sharedImage, 0, "instantiate acquires no textures")
  Assert.isTrue(counters.heldImage > 0, "instantiate resolves held pool images")
  Assert.deepEqual(
    realization.instance.played,
    { { id = "clip1", loopMode = "loop" } },
    "the fresh instance plays its clip looping"
  )
  local again = mod.realize(handle, "saf_test")
  Assert.equal(counters.meshFor, 1, "a second realize reuses the committed generation")
  Assert.equal(counters.pools, 1, "committed realize stages no new pool")
  Assert.notNil(again, "the realized entry returns again")
  restore()
end

function T.preview_static_models_bind_pose_without_playback()
  local mod, _, restore = loadWithStubs(false)
  local handle = mod.newHandle({ loadLua = function() end }, {}, { models = { saf_test = dynamicDescriptor(true) } })
  mod.realize(handle, "saf_test")
  local realization = mod.instantiate(handle, "saf_test")
  Assert.equal(#realization.instance.played, 0, "a preview-static model plays no clips")
  restore()
end

function T.try_realize_pends_without_committing_then_commits_when_resident()
  local mod, counters, restore = loadWithStubs(false)
  local handle = mod.newHandle({ loadLua = function() end }, {}, { models = { saf_test = dynamicDescriptor(false) } })
  counters.tryMeshPending = true
  Assert.isNil(mod.tryRealize(handle, "saf_test"), "a pending mesh keeps tryRealize waiting cooperatively")
  Assert.isNil(committedKey(handle), "a pending attempt commits nothing")
  Assert.notNil(handle._candidate, "the pending candidate generation is retained for the next poll")
  counters.tryMeshPending = false
  counters.tryImagePending = true
  Assert.isNil(mod.tryRealize(handle, "saf_test"), "a pending texture still keeps the model uncommitted")
  Assert.isNil(committedKey(handle), "no partial entry commits on texture pending either")
  counters.tryImagePending = false
  local entry = mod.tryRealize(handle, "saf_test")
  Assert.notNil(entry, "a fully resident model realizes without waiting")
  Assert.equal(handle._committed.entry, entry, "the resident entry commits exactly once")
  Assert.isNil(handle._candidate, "commit consumes the candidate generation")
  Assert.equal(counters.pools, 1, "every pending poll reuses the one candidate pool")
  restore()
end

function T.prefetch_enrolls_geometry_and_textures_without_realizing()
  local mod, counters, restore = loadWithStubs(false)
  local handle = mod.newHandle({ loadLua = function() end }, {}, { models = { saf_test = dynamicDescriptor(false) } })
  mod.prefetch(handle, "saf_test")
  Assert.isTrue(#counters.prefetchShared > 0, "prefetch enrolls the material textures")
  Assert.deepEqual(counters.prefetchGeometry, {}, "dynamic prefetch enrolls through the descriptor batches only")
  Assert.isNil(committedKey(handle), "prefetch realizes nothing")
  Assert.equal(counters.meshFor, 0, "prefetch builds no mesh")
  restore()
end

-- Two descriptors whose distinct native geometry reference tables
-- denote the same bank draw share one physical mesh through the
-- mesh group: cancelling the pending candidate and committing it
-- both leave the committed draw's mesh alive, the other draw of the
-- same bank is a distinct mesh, and releasing the handle releases
-- each physical mesh exactly once. Texture leases the candidate
-- borrowed return to the session owner on discard.
function T.shared_geometry_survives_candidate_cancel_and_commit()
  local mod, counters, restore, imageOwner = loadWithStubs(false)
  local bank = "assets/generated/safari-object-models/geometry/shared.g4gx"
  local refA = { file = bank, drawIndex = 0 }
  local refB = { file = bank, drawIndex = 0 }
  local refC = { file = bank, drawIndex = 1 }
  local models = {
    saf_a = { key = "saf_a", kind = "static", materials = {}, batches = { { geometry = refA } } },
    saf_b = {
      key = "saf_b",
      kind = "nitro-dynamic",
      geometry = refB,
      materials = { { id = "mat1", texture = "tex/base", variants = {} } },
    },
    saf_c = { key = "saf_c", kind = "static", materials = {}, batches = { { geometry = refC } } },
  }
  local handle = mod.newHandle({ loadLua = function() end }, imageOwner, { models = models })
  local entryA = mod.realize(handle, "saf_a")
  local meshA = entryA.staticItems[1].mesh

  counters.tryImagePending = true
  Assert.isNil(mod.tryRealize(handle, "saf_b"), "the candidate pends on its texture after borrowing the shared mesh")
  Assert.equal(imageOwner.activeLeases, 0, "A borrowed no textures and the pending candidate holds none yet")
  mod.discardCandidate(handle)
  Assert.isNil(handle._candidate, "discarding clears the candidate generation")
  Assert.equal(meshA.releases, 0, "cancelling the candidate never releases the committed model's shared mesh")
  Assert.equal(committedKey(handle), "saf_a", "the committed generation survives candidate cancellation")
  Assert.notNil(mod.instantiate(handle, "saf_a"), "the committed model still instantiates after candidate cancel")

  counters.tryImagePending = false
  local entryB = mod.tryRealize(handle, "saf_b")
  Assert.notNil(entryB, "the resident candidate commits")
  Assert.equal(entryB.renderMeshesById.mesh1, meshA, "both generations draw through the one shared physical mesh")
  Assert.equal(meshA.releases, 0, "committing B and retiring A keeps the shared mesh alive")
  Assert.equal(committedKey(handle), "saf_b", "the candidate became the committed generation")

  local entryC = mod.realize(handle, "saf_c")
  local meshC = entryC.staticItems[1].mesh
  Assert.isTrue(meshC ~= meshA, "a different draw of the same bank is a distinct physical mesh")
  Assert.equal(meshA.releases, 1, "retiring B released the shared mesh exactly once")
  mod.release(handle)
  Assert.equal(meshA.releases, 1, "handle release never re-releases a retired mesh")
  Assert.equal(meshC.releases, 1, "the final generation releases its mesh exactly once")
  Assert.equal(imageOwner.activeLeases, 0, "every borrowed texture lease returned to the session owner")
  Assert.isNil(committedKey(handle), "release retires the committed generation")
  restore()
end

-- A pending candidate that borrowed a texture lease before pending
-- on a slow one returns that lease when discarded (the
-- return-to-committed path), leaving the committed generation's
-- borrows untouched; a later selection of the same model stages a
-- fresh generation with fresh playback state.
function T.discarding_a_pending_candidate_returns_its_leases()
  local mod, counters, restore, imageOwner = loadWithStubs(false)
  local models = {
    saf_test = dynamicDescriptor(false),
    saf_other = {
      key = "saf_other",
      kind = "nitro-dynamic",
      materials = {
        { id = "mat1", texture = "tex/fast", variants = {} },
        { id = "mat2", texture = "tex/slow", variants = {} },
      },
    },
  }
  local handle = mod.newHandle({ loadLua = function() end }, imageOwner, { models = models })
  local first = mod.realize(handle, "saf_test")
  local leasesAfterCommit = imageOwner.activeLeases
  Assert.isTrue(leasesAfterCommit > 0, "the committed generation holds its texture leases")

  counters.slowTexture = "tex/slow"
  counters.tryImagePending = true
  Assert.isNil(mod.tryRealize(handle, "saf_other"), "the candidate pends on its slow texture")
  Assert.equal(
    imageOwner.activeLeases,
    leasesAfterCommit + 1,
    "the pending candidate borrowed its fast texture lease"
  )
  mod.discardCandidate(handle)
  Assert.equal(imageOwner.activeLeases, leasesAfterCommit, "discarding the candidate returns its lease exactly once")
  Assert.equal(committedKey(handle), "saf_test", "the committed generation is untouched by the discard")

  counters.tryImagePending = false
  mod.realize(handle, "saf_other")
  Assert.equal(committedKey(handle), "saf_other", "the completed candidate commits on a later selection")
  local restaged = mod.realize(handle, "saf_test")
  Assert.isTrue(restaged ~= first, "reselecting a retired model stages a fresh generation entry")
  mod.release(handle)
  Assert.equal(imageOwner.activeLeases, 0, "release returns every remaining lease")
  restore()
end

function T.failed_realize_leaves_no_generation()
  local mod, counters, restore, imageOwner = loadWithStubs(true)
  local handle = mod.newHandle({ loadLua = function() end }, imageOwner, { models = { saf_test = dynamicDescriptor(false) } })
  local err = Assert.throws(function()
    return mod.realize(handle, "saf_test")
  end)
  Assert.isTrue(tostring(err):find("injected mesh failure", 1, true) ~= nil, "the mesh failure surfaces")
  Assert.isNil(committedKey(handle), "a failed realize commits nothing")
  Assert.isNil(handle._candidate, "a failed realize releases its candidate generation")
  Assert.equal(imageOwner.activeLeases, 0, "a failed realize borrows no lasting leases")
  Assert.isTrue(counters.poolReleases >= 1, "the failed candidate pool released")
  restore()
end

-- One composition witness over the real GpuAssetPool: generation
-- pools are the production pool type, sharing one mesh group over
-- the session image owner. Only the physical boundaries are faked:
-- mesh creation (a counting fake mesh), the worker preparation
-- queue (ready/pending by path, recording takes and cancels), the
-- decoded-lease return, and the controllable session image owner.
-- The pool's own canonical keying, group borrowing, ticket
-- cancellation, and exactly-once release do the work.
function T.real_pool_shares_meshes_and_returns_leases_across_generations()
  local ControllableImageOwner = require("tests.support.ControllableImageOwner")
  local RealPool = require(POOL)
  local createdMeshes = {}
  local fakeGraphics = {
    newImage = function()
      error("the real pool borrows textures from the session image owner", 0)
    end,
    newMesh = function()
      local mesh = { releases = 0 }
      function mesh:setVertices() end
      function mesh:setVertexMap() end
      function mesh:release()
        self.releases = self.releases + 1
      end
      createdMeshes[#createdMeshes + 1] = mesh
      return mesh
    end,
  }
  local function preparedDraw()
    return {
      vertexData = "vertices",
      indexData = "indices",
      vertexCount = 3,
      indexCount = 3,
      indexType = "uint16",
      centerX = 0,
      centerY = 0,
      centerZ = 0,
      minX = 0,
      minY = 0,
      minZ = 0,
      maxX = 1,
      maxY = 1,
      maxZ = 1,
    }
  end
  local bank = "assets/generated/safari-object-models/geometry/shared.g4gx"
  local queue = { requests = {}, cancelled = {}, takes = 0 }
  local function payloadFor(token)
    if token.kind == "g4gx" then
      return { draws = { preparedDraw(), preparedDraw() } }
    end
    return preparedDraw()
  end
  function queue:request(kind, path, priority)
    local token = { kind = kind, path = path, priority = priority }
    self.requests[#self.requests + 1] = token
    return token
  end
  function queue:poll(token)
    if token.path == "bank/pending.g4gx" then
      return "pending"
    end
    return "ready"
  end
  function queue:take(token)
    self.takes = self.takes + 1
    return { value = { kind = token.kind, payload = payloadFor(token) } }
  end
  function queue:wait(token)
    return self:take(token)
  end
  function queue:cancel(token)
    self.cancelled[#self.cancelled + 1] = token
  end
  local decoded = { returns = 0 }
  function decoded:returnLease(lease)
    lease.value = nil
    self.returns = self.returns + 1
    return true
  end
  function decoded:trim() end
  local imageOwner = ControllableImageOwner.new({ held = false })
  imageOwner._preparation = { queue = queue, decoded = decoded }

  local savedPool, savedModule = package.loaded[POOL], package.loaded[MODULE]
  package.loaded[POOL] = {
    new = function(cacheFs, opts)
      opts.graphics = fakeGraphics
      return RealPool.new(cacheFs, opts)
    end,
  }
  package.loaded[MODULE] = nil
  local ok, result = pcall(function()
    local mod = require(MODULE)
    local refA = { file = bank, drawIndex = 0 }
    local refB = { file = bank, drawIndex = 0 }
    local refC = { file = bank, drawIndex = 1 }
    local function wrap(p)
      return { x = "clamp", y = "clamp" }
    end
    local models = {
      saf_a = { key = "saf_a", kind = "static", materials = {}, batches = { { geometry = refA, material = "mat1" } } },
      saf_b = {
        key = "saf_b",
        kind = "static",
        materials = {
          { id = "mat1", texture = "tex/fast", wrap = wrap(), variants = {} },
          { id = "mat2", texture = "tex/slow", wrap = wrap(), variants = {} },
        },
        batches = { { geometry = refB, material = "mat1" } },
      },
      saf_c = { key = "saf_c", kind = "static", materials = {}, batches = { { geometry = refC, material = "mat1" } } },
    }
    local handle = mod.newHandle({ loadLua = function() end, read = function() end }, imageOwner, { models = models })
    local entryA = mod.realize(handle, "saf_a")
    local meshA = entryA.staticItems[1].mesh
    Assert.equal(#createdMeshes, 1, "realizing A uploads one physical mesh")

    imageOwner:withhold("tex/slow")
    mod.prefetch(handle, "saf_b")
    Assert.isNil(mod.tryRealize(handle, "saf_b"), "the real pool candidate pends on its slow texture")
    Assert.equal(imageOwner:outstandingLeases(), 1, "the pending candidate borrowed its fast texture from the real owner")
    Assert.equal(#createdMeshes, 1, "the candidate uploads no second mesh for the shared draw")
    mod.discardCandidate(handle)
    Assert.equal(imageOwner:outstandingLeases(), 0, "cancelling the candidate returns its real texture lease")
    Assert.equal(meshA.releases, 0, "cancelling the candidate never releases the committed shared mesh")
    Assert.notNil(mod.instantiate(handle, "saf_a"), "the committed model still instantiates after candidate cancel")
    Assert.isTrue(#imageOwner.cancelCalls > 0, "discarding the candidate cancels its pending texture ticket at the real owner")
    -- A's live group entry covers the shared draw, so B's candidate
    -- enrolled no duplicate geometry ticket. An uncovered draw's
    -- prefetched candidate, discarded before realization, returns
    -- its queued ticket to the real queue instead.
    local coveredRequests = 0
    for _, request in ipairs(queue.requests) do
      if request.kind == "g4gx" and request.path == bank then
        coveredRequests = coveredRequests + 1
      end
    end
    Assert.equal(coveredRequests, 1, "the covered draw was requested once, by A's demand realization")
    mod.prefetch(handle, "saf_c")
    mod.discardCandidate(handle)
    local cancelledPrefetch = false
    for _, token in ipairs(queue.cancelled) do
      if token.kind == "g4gx" and token.path == bank and token.priority == "prefetch" then
        cancelledPrefetch = true
      end
    end
    Assert.isTrue(cancelledPrefetch, "discarding the candidate cancels its queued geometry ticket at the real queue")
    Assert.equal(meshA.releases, 0, "the committed generation survives both candidate discards")

    imageOwner.withheld["tex/slow"] = nil
    local entryB = mod.tryRealize(handle, "saf_b")
    Assert.notNil(entryB, "the resident candidate commits through the real pool")
    Assert.equal(entryB.staticItems[1].mesh, meshA, "both generations draw through the one shared physical mesh")
    Assert.equal(#createdMeshes, 1, "committing B uploads no duplicate mesh")
    Assert.equal(meshA.releases, 0, "committing B and retiring A keeps the shared mesh alive")

    local entryC = mod.realize(handle, "saf_c")
    local meshC = entryC.staticItems[1].mesh
    Assert.isTrue(meshC ~= meshA, "a different draw of the same bank is a distinct physical mesh")
    Assert.equal(#createdMeshes, 2, "the other draw uploads its own mesh")
    Assert.equal(meshA.releases, 1, "retiring B releases the shared mesh exactly once")
    mod.release(handle)
    Assert.equal(meshA.releases, 1, "handle release never re-releases a retired mesh")
    Assert.equal(meshC.releases, 1, "the final generation releases its mesh exactly once")
    Assert.equal(imageOwner:outstandingLeases(), 0, "every borrowed texture lease returned to the session owner")
    Assert.equal(imageOwner:outstandingTickets(), 0, "no abandoned texture ticket stays charged to the owner")
    Assert.isTrue(decoded.returns > 0, "decoded geometry leases returned to their owner")
  end)
  package.loaded[POOL] = savedPool
  package.loaded[MODULE] = savedModule
  if not ok then
    error(result, 0)
  end
end

return { tests = T }
