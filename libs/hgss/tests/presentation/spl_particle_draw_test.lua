-- SplParticleDraw contracts over a recording graphics namespace.

local Assert = require("tests.support.Assert")
local SplParticleDraw = require("libs.hgss.src.presentation.SplParticleDraw")

local T = {}

local function image(name)
  return {
    name = name,
    getWidth = function()
      return 8
    end,
    getHeight = function()
      return 8
    end,
  }
end

local function particle(overrides)
  local value = {
    x = 0,
    y = 0,
    z = 0,
    ex = 0,
    ey = 0,
    ez = 0,
    vx = 0,
    vy = 0,
    vz = 0,
    baseAlpha = 31,
    animAlpha = 31,
    baseScale = 4096,
    animScale = 4096,
    colorRgb = { r = 31, g = 0, b = 31 },
    rtt = 0,
    texNo = 0,
  }
  for key, v in pairs(overrides or {}) do
    value[key] = v
  end
  return value
end

local function record(overrides)
  local value = {
    aspect = 1,
    sclAnmDirect = 0,
    drawType = 0,
    dbbScale = 0,
    texRepeat = { s = 0, t = 0 },
    child = { drawType = 0, texRepeat = { s = 1, t = 0 }, texNo = 9 },
  }
  for key, v in pairs(overrides or {}) do
    value[key] = v
  end
  return value
end

-- Battle-default manager camera behind overlay draws: the shared
-- producer reads the simulation camera, so camera-less unit sims would
-- exercise only the degenerate fallback. These values mirror the
-- Simulation.new defaults the field, opening, and evolution panes run.
local function simulate(runtimes)
  return {
    emitters = runtimes,
    camera = {
      x = 0,
      y = 0,
      z = 16384,
      targetX = 0,
      targetY = 0,
      targetZ = 0,
      upX = 0,
      upY = 4096,
      upZ = 0,
      distance = 16384,
      halfFov = 8192,
      aspect = 5461,
      near = 4096,
      far = 3686400,
      perspective = 0,
    },
  }
end

local function runtime(rec, particles, children)
  return { record = rec, particles = particles or {}, children = children or {} }
end

local function options(images)
  return {
    centerX = 128,
    centerY = 96,
    resolveTexture = function(_, p, child)
      return images[child ~= nil and "child" or p.texNo]
    end,
  }
end

local FakeGraphics = require("tests.support.FakeGraphics")

-- A rasterizer stand-in behind the blit contract: it records the exact
-- primitives each draw hands over and returns a borrowed raster canvas.
local function fakePassWith(raster)
  local rendered = {}
  local pass = { rendered = rendered }
  function pass:renderParticles(graphics, primitives)
    rendered[#rendered + 1] = { graphics = graphics, primitives = primitives }
    return raster
  end
  return pass
end

local function rasterStub()
  return { stub = "raster" }
end

local function blitDraws(graphics, raster)
  local found = {}
  for _, entry in ipairs(graphics.draws) do
    if entry.image == raster then
      found[#found + 1] = entry
    end
  end
  return found
end

-- Draws present the shared exact raster at the pane origin: the clip-space
-- origin maps onto the pane center, so the blit offset is the center minus
-- the 128x96 lattice half extents, under explicit host alpha blending.
function T.presenter_blits_the_exact_raster_at_the_pane_origin()
  local graphics = FakeGraphics.new({})
  local raster = rasterStub()
  local pass = fakePassWith(raster)
  local images = { [0] = image("a") }
  local sim = simulate({ runtime(record(), { particle({ x = 1, y = 2, texNo = 0 }) }) })
  SplParticleDraw.draw(graphics, pass, sim, {
    centerX = 128,
    centerY = 96,
    resolveTexture = function(_, p, child)
      return images[child ~= nil and "child" or p.texNo]
    end,
  })
  Assert.equal(#pass.rendered, 1, "one exact raster covers the draw")
  Assert.equal(#pass.rendered[1].primitives, 1, "the raster consumes the collected primitive")
  Assert.equal(pass.rendered[1].primitives[1].texNo, 0, "collected primitives carry their texture identity")
  local blits = blitDraws(graphics, raster)
  Assert.equal(#blits, 1, "one blit presents the raster")
  Assert.equal(blits[1].x, 0, "the clip origin lands on the pane center")
  Assert.equal(blits[1].y, 0, "the clip middle lands on the pane middle")
  Assert.deepEqual(
    graphics.blendModes[#graphics.blendModes],
    { "alpha", "alphamultiply" },
    "the blit sets explicit host blending"
  )
  Assert.equal(graphics.pushDepth(), 0, "the blit restores the graphics stack")
  local red, green, blue, alpha = graphics.getColor()
  Assert.deepEqual({ red, green, blue, alpha }, { 1, 1, 1, 1 }, "the draw color resets")
end

function T.presenter_centers_the_raster_on_non_origin_panes()
  local graphics = FakeGraphics.new({})
  local raster = rasterStub()
  local pass = fakePassWith(raster)
  local images = { [0] = image("a") }
  local sim = simulate({ runtime(record(), { particle() }) })
  SplParticleDraw.draw(graphics, pass, sim, {
    centerX = 128,
    centerY = 120,
    resolveTexture = function(_, p)
      return images[p.texNo]
    end,
  })
  local blits = blitDraws(graphics, raster)
  Assert.equal(#blits, 1, "one blit presents the raster")
  Assert.equal(blits[1].x, 0, "the raster keeps its lattice anchoring in x")
  Assert.equal(blits[1].y, 24, "the raster shifts so the clip origin lands on the egg")
end

function T.presenter_skips_graphics_entirely_without_primitives()
  local graphics = FakeGraphics.new({})
  local rendered = {}
  local pass = {}
  function pass:renderParticles(_, primitives)
    rendered[#rendered + 1] = primitives
    return {}
  end
  local sim = simulate({ runtime(record(), { particle({ baseAlpha = 0 }) }) })
  SplParticleDraw.draw(graphics, pass, sim, {
    centerX = 128,
    centerY = 96,
    resolveTexture = function(_, p)
      return p.texNo
    end,
  })
  Assert.equal(#rendered, 0, "alpha-zero particles rasterize nothing")
  Assert.equal(#graphics.draws, 0, "alpha-zero particles draw nothing")
end

function T.presenter_attaches_staged_coverage_by_tex_no()
  local graphics = FakeGraphics.new({})
  local pass = fakePassWith(rasterStub())
  local sim = simulate({ runtime(record(), { particle({ texNo = 3 }), particle({ texNo = 0 }) }) })
  SplParticleDraw.draw(graphics, pass, sim, {
    centerX = 128,
    centerY = 96,
    resolveTexture = function(_, p)
      return p.texNo
    end,
    textureAlphaUsage = {
      [3] = { hasZero = false, hasPartial = true, hasOpaque = true },
      [0] = { hasZero = false, hasPartial = false, hasOpaque = true },
    },
  })
  local primitives = pass.rendered[1].primitives
  Assert.equal(#primitives, 2, "both particles reach the rasterizer")
  local byTexNo = {}
  for _, primitive in ipairs(primitives) do
    byTexNo[primitive.texNo] = primitive
  end
  Assert.deepEqual(
    byTexNo[3].alphaUsage,
    { hasZero = false, hasPartial = true, hasOpaque = true },
    "translucent textures keep their exact coverage"
  )
  Assert.deepEqual(
    byTexNo[0].alphaUsage,
    { hasZero = false, hasPartial = false, hasOpaque = true },
    "opaque textures keep their exact coverage"
  )
end

function T.presenter_missing_map_entry_fails_loudly()
  local graphics = FakeGraphics.new({})
  local pass = fakePassWith(rasterStub())
  local sim = simulate({ runtime(record(), { particle({ texNo = 9 }) }) })
  local ok = pcall(SplParticleDraw.draw, graphics, pass, sim, {
    centerX = 128,
    centerY = 96,
    resolveTexture = function(_, p)
      return p.texNo
    end,
    textureAlphaUsage = { [0] = { hasZero = true, hasOpaque = true } },
  })
  Assert.isTrue(not ok, "a staged map must name every drawn texture")
end

function T.presenter_blanket_without_staged_maps()
  local graphics = FakeGraphics.new({})
  local pass = fakePassWith(rasterStub())
  local sim = simulate({ runtime(record(), { particle({ texNo = 0 }) }) })
  SplParticleDraw.draw(graphics, pass, sim, {
    centerX = 128,
    centerY = 96,
    resolveTexture = function(_, p)
      return p.texNo
    end,
  })
  local primitive = pass.rendered[1].primitives[1]
  Assert.deepEqual(
    primitive.alphaUsage,
    { hasZero = true, hasOpaque = true },
    "legacy rigs without compiled usage keep the picture blanket"
  )
  Assert.isNil(primitive.textureFormat, "legacy rigs carry no stale texture format")
end

function T.system_draw_collects_across_systems_and_blits_once()
  local graphics = FakeGraphics.new({})
  local raster = rasterStub()
  local pass = fakePassWith(raster)
  local function system(texNo, z)
    return {
      simulation = simulate({ runtime(record(), { particle({ texNo = texNo, z = z }) }) }),
      textures = { [texNo] = texNo },
    }
  end
  -- Nearest-first input order proves the shared collector (not the pane)
  -- owns submission order: the rasterizer receives z = 1 before z = -2.
  local systems = { system(0, 1), system(1, -2) }
  SplParticleDraw.drawSystems(graphics, pass, systems, 128, 96)
  Assert.equal(#pass.rendered, 1, "one exact raster covers the scene")
  local primitives = pass.rendered[1].primitives
  Assert.equal(#primitives, 2, "every system contributes its polygons")
  Assert.equal(primitives[1].texNo, 0, "the first submitted system stays first")
  Assert.equal(primitives[2].texNo, 1, "the second submitted system stays second")
  local blits = blitDraws(graphics, raster)
  Assert.equal(#blits, 1, "one blit presents the raster")
  Assert.equal(blits[1].x, 0, "the raster blits from the lattice origin")
  Assert.equal(blits[1].y, 0, "the raster blits from the lattice middle")
  Assert.equal(graphics.pushDepth(), 0, "the system draw restores the graphics stack")
end

function T.system_draw_with_nil_systems_draws_nothing()
  local graphics = FakeGraphics.new({})
  local rendered = {}
  local pass = {}
  function pass:renderParticles(_, primitives)
    rendered[#rendered + 1] = primitives
    return {}
  end
  SplParticleDraw.drawSystems(graphics, pass, nil, 128, 96)
  Assert.equal(#rendered, 0, "no systems rasterize nothing")
  Assert.equal(#graphics.draws, 0, "no systems draw nothing")
end


-- Battle composition consumes an ordered, pure homogeneous primitive array
-- from the captured simulation state: one record per native polygon with
-- clip-space positions, normalized UVs, and material state, in native
-- submission order. Host drawing never re-sorts it and simulation never
-- advances while producing it.
function T.primitive_production_is_a_pure_ordered_clip_space_array()
  Assert.isTrue(
    type(SplParticleDraw.appendPrimitives) == "function",
    "battle composition consumes one pure ordered primitive producer instead of " .. "the overlay draw path"
  )
end

local function geometryRecord(overrides)
  local value = record({
    aspect = 1,
    sclAnmDirect = 0,
    drawType = 0,
    dbbScale = 0,
    texRepeat = { s = 0, t = 0 },
    reverseTex = { s = false, t = false },
    polygonRotationAxis = "y",
    polygonPlane = "xy",
  })
  for key, v in pairs(overrides or {}) do
    value[key] = v
  end
  return value
end

local function geometryCamera()
  return {
    x = 0,
    y = 0,
    z = 16384,
    targetX = 0,
    targetY = 0,
    targetZ = 0,
    upX = 0,
    upY = 4096,
    upZ = 0,
    distance = 16384,
    angleX = 0,
    angleY = 0,
    angleZ = 0,
    halfFov = 8192,
    aspect = 5461,
    near = 4096,
    far = 3686400,
    perspective = 1,
  }
end

local function geometryRuntime(rec, particles, children)
  return {
    record = rec,
    resource = { position = { x = 0, y = 0, z = 0 } },
    particles = particles or {},
    children = children or {},
  }
end

local function centeredParticle(overrides)
  local value = particle({
    x = 0,
    y = 0,
    z = 0,
    ex = 0,
    ey = 0,
    ez = 0,
    vx = 0,
    vy = 0,
    vz = 1,
    baseScale = 4096,
    animScale = 4096,
    baseAlpha = 31,
    animAlpha = 31,
    rtt = 0,
    pid = 6,
    colorRgb = { r = 31, g = 31, b = 31 },
  })
  for key, v in pairs(overrides or {}) do
    value[key] = v
  end
  return value
end

function T.orthographic_projection_centers_the_world_origin_with_real_depth()
  local camera = geometryCamera()
  local sim = { emitters = { geometryRuntime(geometryRecord(), { centeredParticle() }) } }
  local primitives = SplParticleDraw.appendPrimitives(sim, camera, function()
    return nil
  end, {})
  Assert.equal(#primitives, 1, "one live particle appends one polygon")
  local vertices = primitives[1].vertices
  local centerX = (vertices[1].clipX + vertices[2].clipX + vertices[3].clipX + vertices[4].clipX) / 4
  local centerY = (vertices[1].clipY + vertices[2].clipY + vertices[3].clipY + vertices[4].clipY) / 4
  Assert.equal(centerX, 0, "the world origin projects to the clip center")
  Assert.equal(centerY, 0, "the world origin projects to the clip middle")
  for _, vertex in ipairs(vertices) do
    Assert.equal(vertex.clipW, 4096, "the orthographic quad keeps a constant w")
  end
  Assert.isTrue(math.abs(vertices[1].clipX) > 100, "the projected half width is real, not a unit placeholder")
  Assert.isTrue(math.abs(vertices[1].clipY) > 100, "the projected half height is real, not a unit placeholder")
  Assert.equal(vertices[1].clipX, -vertices[2].clipX, "the quad stays symmetric in x")
  Assert.equal(vertices[1].clipY, -vertices[4].clipY, "the quad stays symmetric in y")
  Assert.equal(primitives[1].polygonId, 6, "the primitive carries the per-tick polygon identity")
end

-- Directional billboards cross the velocity with the camera z axis
-- (cmr->_02/_12/_22: the third row of the view, not the third column).
-- Under a 45-degree tilted camera the third column points along (0,-1,1)
-- while the true z axis points along (0,1,1), so motion along (0,-1,1)
-- crosses the z axis and must draw; only a column-based cross would
-- wrongly discard it as view-parallel.
function T.directional_billboards_cross_the_camera_z_axis()
  local camera = geometryCamera()
  camera.y = 16384
  local rec = geometryRecord({ drawType = 1 })
  local function drawn(vx, vy, vz)
    local sim =
      { emitters = { geometryRuntime(rec, { centeredParticle({ vx = vx, vy = vy, vz = vz }) }) } }
    return #SplParticleDraw.appendPrimitives(sim, camera, function()
      return nil
    end, {})
  end
  Assert.equal(drawn(0, -1, 1), 1, "column-parallel motion still crosses the camera z axis")
  Assert.equal(drawn(1, 0, 0), 1, "screen-parallel motion keeps drawing under the tilted camera")
end

function T.positive_rotation_turns_corners_counterclockwise()
  local camera = geometryCamera()
  local function quadAt(rtt)
    local sim = { emitters = { geometryRuntime(geometryRecord(), { centeredParticle({ rtt = rtt }) }) } }
    local primitives = SplParticleDraw.appendPrimitives(sim, camera, function()
      return nil
    end, {})
    return primitives[1].vertices
  end
  local resting = quadAt(0)
  local turned = quadAt(16384)
  Assert.equal(turned[1].clipX, resting[4].clipX, "a quarter turn moves the top-left corner to the bottom-left x")
  Assert.equal(turned[1].clipY, resting[4].clipY, "a quarter turn moves the top-left corner to the bottom-left y")
  Assert.equal(turned[2].clipX, resting[1].clipX, "a quarter turn moves the top-right corner to the top-left x")
  Assert.equal(turned[2].clipY, resting[1].clipY, "a quarter turn moves the top-right corner to the top-left y")
end

function T.parent_and_child_matrix_orders_differ_for_stretched_quads()
  local camera = geometryCamera()
  local function quadsFor(aspect)
    local rec = geometryRecord({ aspect = aspect, drawType = 2, polygonPlane = "xz" })
    rec.child = {
      drawType = 2,
      polygonRotationAxis = "y",
      polygonPlane = "xz",
      texRepeat = { s = 0, t = 0 },
    }
    local made = centeredParticle({ rtt = 8192 })
    local sim = { emitters = { geometryRuntime(rec, { made }, {}) } }
    local view, proj = SplParticleDraw.cameraViewProjection(sim, camera)
    local runtime = sim.emitters[1]
    local parent = SplParticleDraw.particleClipQuad(runtime, made, nil, view, proj)
    local child = SplParticleDraw.particleClipQuad(runtime, made, rec.child, view, proj)
    return parent, child
  end
  local uniformParent, uniformChild = quadsFor(1)
  Assert.equal(uniformParent[1].x, uniformChild[1].x, "uniform scale commutes across the rotation")
  Assert.equal(uniformParent[1].y, uniformChild[1].y, "uniform scale commutes in y")
  local stretchedParent, stretchedChild = quadsFor(2)
  Assert.isTrue(
    stretchedParent[1].x ~= stretchedChild[1].x or stretchedParent[1].y ~= stretchedChild[1].y,
    "stretched scale before rotation differs from rotation before scale"
  )
end

function T.uv_spans_follow_repeat_powers_and_mirror_flags()
  local camera = geometryCamera()
  local rec = geometryRecord({ texRepeat = { s = 1, t = 2 }, reverseTex = { s = true, t = false } })
  rec.child = {
    drawType = 0,
    texRepeat = { s = 0, t = 1 },
    reverseTex = { s = false, t = true },
  }
  local sim = {
    emitters = { geometryRuntime(rec, { centeredParticle() }, { centeredParticle() }) },
  }
  local primitives = SplParticleDraw.appendPrimitives(sim, camera, function()
    return nil
  end, {})
  Assert.equal(#primitives, 2, "parent and child both append in native order")
  local parent, child = primitives[1], primitives[2]
  Assert.equal(parent.vertices[2].u, -2, "the parent signed s span negates its x2 repeat")
  Assert.equal(parent.vertices[3].v, 4, "the parent t span tiles its x4 repeat")
  Assert.equal(child.vertices[2].u, 1, "the child keeps its own s span")
  Assert.equal(child.vertices[3].v, -2, "the child signed t span negates its x2 repeat")
end

-- The shared system collector feeds the battle compositor and the
-- evolution pane from identical primitives: compiled per-texture coverage
-- rides each primitive, while sets without compiled usage keep the
-- picture blanket instead of hardening translucent texels.
function T.system_collection_attaches_compiled_coverage_per_texture()
  local opaque, glass = image("opaque"), image("glass")
  local sim = simulate({ runtime(record(), { particle({ texNo = 0 }), particle({ texNo = 1 }) }) })
  local systems = {
    {
      simulation = sim,
      textures = { [0] = opaque, [1] = glass },
      textureAlphaUsage = {
        [0] = { hasZero = false, hasPartial = false, hasOpaque = true },
        [1] = { hasZero = false, hasPartial = true, hasOpaque = true },
      },
    },
  }
  local primitives = SplParticleDraw.collectSystemsPrimitives(systems)
  Assert.equal(#primitives, 2, "both system particles append")
  local byMaterial = {}
  for _, primitive in ipairs(primitives) do
    byMaterial[primitive.material] = primitive.alphaUsage
  end
  Assert.deepEqual(
    byMaterial[opaque],
    { hasZero = false, hasPartial = false, hasOpaque = true },
    "opaque textures keep their exact coverage"
  )
  Assert.deepEqual(
    byMaterial[glass],
    { hasZero = false, hasPartial = true, hasOpaque = true },
    "translucent textures keep their exact coverage"
  )
  local blanketSim = simulate({ runtime(record(), { particle({ texNo = 0 }) }) })
  local blanket = SplParticleDraw.collectSystemsPrimitives({ { simulation = blanketSim, textures = { [0] = opaque } } })
  Assert.deepEqual(
    blanket[1].alphaUsage,
    { hasZero = true, hasOpaque = true },
    "sets without compiled usage keep the picture blanket"
  )
end

-- A submitted system missing its simulation or its texture table is
-- malformed, never empty: collection fails loudly instead of erasing
-- a live effect behind an empty primitive list. A genuinely empty
-- system (simulation present, texture table present, no particles)
-- stays legal and collects nothing.
function T.system_collection_rejects_incomplete_systems()
  local sim = simulate({ runtime(record(), { particle() }) })
  Assert.throws(function()
    SplParticleDraw.collectSystemsPrimitives({ { simulation = sim } })
  end, "a system without its texture table fails collection")
  Assert.throws(function()
    SplParticleDraw.collectSystemsPrimitives({ { textures = {} } })
  end, "a system without its simulation fails collection")
  local empty = SplParticleDraw.collectSystemsPrimitives({ { simulation = simulate({}), textures = {} } })
  Assert.equal(#empty, 0, "an empty system collects no primitives")
end

return { tests = T }
