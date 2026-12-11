-- Field presentation tests: HGSS scene policy is translated into a plain
-- frame and the queue is built once before the NDS renderer is called.

local Assert = require("tests.support.Assert")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local GxRenderer = require("libs.nds.src.love.GxRenderer")
local Matrix4 = require("libs.math.src.Matrix4")

local T = {}

local function lightingRecord(endHalfSeconds, diffuseRgb555)
  return {
    endHalfSeconds = endHalfSeconds,
    lights = {
      { enabled = true, colorRgb555 = diffuseRgb555, vectorFx12 = { 0, 0, -4096 } },
      { enabled = false, colorRgb555 = 0, vectorFx12 = { 0, 0, 0 } },
      { enabled = false, colorRgb555 = 0, vectorFx12 = { 0, 0, 0 } },
      { enabled = false, colorRgb555 = 0, vectorFx12 = { 0, 0, 0 } },
    },
    diffuseRgb555 = diffuseRgb555,
    ambientRgb555 = 0,
    specularRgb555 = 0,
    emissionRgb555 = 0,
  }
end

-- Builds the fixed camera/scene inputs shared by the identity/frame tests
-- below: a distinguishable world projection, a distinguishable billboard
-- projection, and a two-record lighting table so time-of-day selection is
-- independently observable from the draw-record identity assertions.
local function fixtureDraw(gxRenderer, includeSprites)
  local fieldRenderer = FieldRenderer.new({ gxRenderer = gxRenderer })
  local view = Matrix4.identity()
  local worldProjection = Matrix4.identity()
  worldProjection[1] = 2
  local billboardProjection = Matrix4.identity()
  billboardProjection[1] = 3
  local camera = {
    zoom = 1,
    far = 400,
    view = function()
      return view
    end,
    projection = function()
      return worldProjection
    end,
    billboardProjection = function()
      return billboardProjection
    end,
  }
  local ordinaryItem = {
    alphaClass = "opaque",
    center = { 0, 0, 0 },
    transform = view,
  }
  local fieldEffectItem = {
    alphaClass = "opaque",
    center = { 0, 0, 0 },
    transform = view,
    fieldEffect = "tall_grass",
  }
  local spriteItem = {
    alphaClass = "opaque",
    center = { 0, 0, 0 },
    transform = view,
  }
  local morning = lightingRecord(10, 1)
  local evening = lightingRecord(43200, 2)
  local sceneRuntime = {
    lighting = { records = { morning, evening } },
    fieldTimeSeconds = 20,
    edgeColors = { [0] = 0 },
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = {} },
  }
  local presentationPixelScale = 3 ---@type integer?
  local spriteItems = { spriteItem }
  if includeSprites == false then
    presentationPixelScale = nil
    spriteItems = nil
  end
  fieldRenderer:draw(
    sceneRuntime,
    camera,
    { { ordinaryItem, fieldEffectItem } },
    spriteItems,
    { worldViewport = { x = 0, y = 0, width = 1, height = 1 } },
    0,
    presentationPixelScale
  )
  return {
    fieldRenderer = fieldRenderer,
    worldProjection = worldProjection,
    billboardProjection = billboardProjection,
    ordinaryItem = ordinaryItem,
    fieldEffectItem = fieldEffectItem,
    spriteItem = spriteItem,
    evening = evening,
    sceneRuntime = sceneRuntime,
    camera = camera,
  }
end

function T.forwards_original_queue_and_sprite_records_to_the_gx_backend()
  local captured
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      captured = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fixture = fixtureDraw(fakeRenderer)

  Assert.equal(captured.lighting, fixture.evening, "HGSS time-of-day selection happens above the NDS renderer")
  Assert.isTrue(captured.queue.opaque[1] == fixture.ordinaryItem, "the ordinary item reaches GX by identity")
  Assert.isTrue(captured.queue.opaque[2] == fixture.fieldEffectItem, "the field-effect item reaches GX by identity")
  Assert.isTrue(captured.spriteItems[1] == fixture.spriteItem, "the sprite record reaches GX by identity")
  Assert.equal(captured.worldProjection, fixture.worldProjection, "the world projection is a frame-level field")
  Assert.equal(
    captured.billboardProjection,
    fixture.billboardProjection,
    "the billboard projection is a frame-level field"
  )
  Assert.equal(captured.cameraZoom, fixture.camera.zoom, "the camera zoom reaches the NDS frame independently")
  Assert.equal(captured.presentationPixelScale, 3, "the field presentation scale reaches the NDS frame")
  Assert.isNil(captured.sceneRuntime, "the frame does not leak the HGSS scene runtime")
  Assert.isNil(captured.camera, "the frame does not leak the camera object")
end

function T.no_sprite_draw_forwards_camera_zoom_without_a_presentation_scale()
  local frames = {}
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      frames[#frames + 1] = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fixture = fixtureDraw(fakeRenderer, false)

  Assert.equal(#frames, 1, "a no-sprite field draw reaches the backend exactly once")
  Assert.equal(frames[1].cameraZoom, fixture.camera.zoom, "camera zoom is still forwarded without sprites")
  Assert.isNil(frames[1].presentationPixelScale, "no-sprite frames carry no presentation-scale policy")
  Assert.equal(frames[1].queue.opaque[1], fixture.ordinaryItem, "the world queue is unchanged by scale decoupling")
end

function T.repeated_draws_reuse_the_same_queue_pass_array_identities()
  local frames = {}
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      frames[#frames + 1] = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fixture = fixtureDraw(fakeRenderer)
  local firstQueue = frames[1].queue
  local firstOpaque = firstQueue.opaque

  fixture.fieldRenderer:draw(
    fixture.sceneRuntime,
    fixture.camera,
    { { fixture.ordinaryItem, fixture.fieldEffectItem } },
    { fixture.spriteItem },
    { worldViewport = { x = 0, y = 0, width = 1, height = 1 } },
    0,
    3
  )

  Assert.equal(frames[2].queue, firstQueue, "the renderer-owned queue scratch is reused across draws")
  Assert.equal(frames[2].queue.opaque, firstOpaque, "the opaque pass array identity is reused across draws")
end

function T.blended_entries_stay_the_render_queues_own_wrapper_around_the_original_item()
  local captured
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      captured = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fieldRenderer = FieldRenderer.new({ gxRenderer = fakeRenderer })
  local view = Matrix4.identity()
  local camera = {
    zoom = 1,
    far = 400,
    view = function()
      return view
    end,
    projection = function()
      return view
    end,
    billboardProjection = function()
      return view
    end,
  }
  local translucentItem = {
    alphaClass = "translucent",
    center = { 0, 0, -1 },
    transform = view,
  }
  local sceneRuntime = {
    edgeColors = { [0] = 0 },
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = {} },
  }
  fieldRenderer:draw(
    sceneRuntime,
    camera,
    { { translucentItem } },
    nil,
    { worldViewport = { x = 0, y = 0, width = 1, height = 1 } },
    0
  )

  Assert.isTrue(
    captured.queue.blended[1].item == translucentItem,
    "the blended entry's item is the original translucent record, not a further copy"
  )
  Assert.equal(
    captured.queue.blended[1],
    fieldRenderer._queueScratch.blended[1],
    "FieldRenderer allocates no second wrapper around the RenderQueue-owned blended entry"
  )
end

function T.stats_borrow_the_backend_diagnostics_table_by_identity()
  local stats = { geometrySubmissions = 0 }
  local backend = {
    stats = stats,
    draw = function() end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local renderer = FieldRenderer.new({ gxRenderer = backend })

  Assert.equal(renderer.stats, stats, "field diagnostics directly expose the backend's retained table")
  renderer:release()
end

-- The wrapper's own clear color is a frame-level input to GX, so two
-- FieldRenderer instances sharing one GX backend can each request their own
-- clear color without mutating shared backend state.
function T.frame_clear_color_is_wrapper_local_when_sharing_one_backend()
  local frames = {}
  local sharedBackend = {
    stats = {},
    draw = function(_, frame)
      frames[#frames + 1] = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local firstColor = { 1, 0, 0, 1 }
  local secondColor = { 0, 1, 0, 1 }
  local first = FieldRenderer.new({ gxRenderer = sharedBackend, clearColor = firstColor })
  local second = FieldRenderer.new({ gxRenderer = sharedBackend, clearColor = secondColor })
  local view = Matrix4.identity()
  local camera = {
    zoom = 1,
    far = 400,
    view = function()
      return view
    end,
    projection = function()
      return view
    end,
    billboardProjection = function()
      return view
    end,
  }
  local sceneRuntime = {
    edgeColors = { [0] = 0 },
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = {} },
  }
  local viewport = { worldViewport = { x = 0, y = 0, width = 1, height = 1 } }

  first:draw(sceneRuntime, camera, nil, nil, viewport, 0, 3)
  second:draw(sceneRuntime, camera, nil, nil, viewport, 0, 3)

  Assert.equal(frames[1].clearColor, firstColor, "the first wrapper submits its own clear color on its frame")
  Assert.equal(frames[2].clearColor, secondColor, "the second wrapper submits its own clear color on its frame")

  second:release()
  first:draw(sceneRuntime, camera, nil, nil, viewport, 0, 3)
  Assert.equal(
    frames[3].clearColor,
    firstColor,
    "the shared backend remains usable and still receives the first wrapper's clear color"
  )
end

-- Releasing a wrapper that borrowed its GX backend must never release that
-- backend; only the wrapper that constructed the backend owns it.
function T.borrowed_wrapper_release_never_releases_the_shared_backend()
  local releaseCalls = 0
  local sharedBackend = {
    stats = {},
    draw = function() end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function()
      releaseCalls = releaseCalls + 1
    end,
  }
  local borrower = FieldRenderer.new({ gxRenderer = sharedBackend })
  borrower:release()
  Assert.equal(releaseCalls, 0, "a borrowed backend is never released by the borrowing wrapper")
end

-- A wrapper that constructs its own backend (no gxRenderer supplied) owns it
-- and releases it exactly once.
---@class FieldRendererCountedShader : GxRenderer.Shader
---@field releaseCount integer
function T.owning_wrapper_releases_its_constructed_backend_exactly_once()
  local owner = FieldRenderer.new({
    graphics = {
      newShader = function(source)
        return {
          source = source,
          releaseCount = 0,
          release = function(self)
            self.releaseCount = self.releaseCount + 1
          end,
        }
      end,
    },
    readSource = function()
      return "source"
    end,
  })
  local backend = owner.gxRenderer
  local shader, edgeShader, worldShader = backend.shader, backend.edgeShader, backend.worldShader
  ---@cast shader FieldRendererCountedShader
  ---@cast edgeShader FieldRendererCountedShader
  ---@cast worldShader FieldRendererCountedShader
  owner:release()
  Assert.equal(shader.releaseCount, 1, "the owning wrapper releases the shader it constructed exactly once")
  Assert.equal(edgeShader.releaseCount, 1, "the owning wrapper releases the edge shader it constructed")
  Assert.equal(worldShader.releaseCount, 1, "the owning wrapper releases the world shader it constructed")
end

-- The HGSS field wrapper owns the backend translucency policy: an owned
-- backend with no explicit mode inherits the reusable approximate default,
-- while an explicit exact choice still wins. The backend already publishes
-- its resolved mode, so no new product seam is needed to observe it.
local function headlessBackendOptions(extra)
  local options = {
    graphics = {
      newShader = function(source)
        return {
          source = source,
          release = function() end,
        }
      end,
    },
    readSource = function()
      return "source"
    end,
  }
  if extra ~= nil then
    for key, value in pairs(extra) do
      options[key] = value
    end
  end
  return options
end

-- Constructing the owned backend must not write the default back into the
-- caller-owned options table.
function T.owned_field_backend_construction_leaves_caller_options_unmutated()
  local callerOpts = headlessBackendOptions()
  local owner = FieldRenderer.new(callerOpts)
  Assert.isNil(callerOpts.translucencyMode, "the HGSS field default must not leak into the caller-owned options table")
  owner:release()
end

-- One redraw through the fixture renderer with the same world and sprite
-- records, used by the frame-reuse contract below.
local function fieldRendererDrawForReuse(fixture)
  fixture.fieldRenderer:draw(
    fixture.sceneRuntime,
    fixture.camera,
    { { fixture.ordinaryItem, fixture.fieldEffectItem } },
    { fixture.spriteItem },
    { worldViewport = { x = 0, y = 0, width = 1, height = 1 } },
    0,
    3
  )
end

-- The ordinary field frame reuses one Gx frame record: repeated draws hand
-- the backend the identical table with freshly overwritten fields, so no
-- per-frame frame allocation remains on the steady 3D path.
function T.repeated_draws_reuse_the_gx_frame_record()
  local frames = {}
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      frames[#frames + 1] = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fixture = fixtureDraw(fakeRenderer)
  fixture.camera.zoom = 2
  fieldRendererDrawForReuse(fixture)
  Assert.equal(#frames, 2, "both draws reach the backend")
  Assert.isTrue(frames[2] == frames[1], "the Gx frame record is reused across draws")
  Assert.equal(frames[2].cameraZoom, 2, "the reused record carries the overwritten camera zoom")
  Assert.equal(frames[2].lighting, fixture.evening, "the reused record still carries the selected time-of-day lighting")
  Assert.isTrue(
    frames[2].queue.opaque[1] == fixture.ordinaryItem,
    "the reused record still carries the rebuilt world queue"
  )
end

-- Time-of-day lighting selection rescans the profile records only when the
-- effective half-second bucket or the profile identity changes: repeated
-- draws at unchanged inputs reuse the selection without calling back into
-- the profile search.
function T.lighting_selection_rescans_only_on_effective_time_or_profile_change()
  local FieldLightProfile = require("libs.assets.src.field.FieldLightProfile")
  local originalSelect = FieldLightProfile.select
  local selectCalls = 0
  FieldLightProfile.select = function(...)
    selectCalls = selectCalls + 1
    return originalSelect(...)
  end
  local ok, err = pcall(function()
    local frames = {}
    local fakeRenderer = {
      stats = {},
      draw = function(_, frame)
        frames[#frames + 1] = frame
      end,
      presentedSpriteFacts = function()
        return {}
      end,
      release = function() end,
    }
    local fixture = fixtureDraw(fakeRenderer)
    local redraw = function()
      fixture.fieldRenderer:draw(
        fixture.sceneRuntime,
        fixture.camera,
        { { fixture.ordinaryItem, fixture.fieldEffectItem } },
        { fixture.spriteItem },
        { worldViewport = { x = 0, y = 0, width = 1, height = 1 } },
        0,
        3
      )
    end
    redraw()
    redraw()
    Assert.equal(selectCalls, 1, "unchanged lighting inputs select the profile record once")
    Assert.equal(frames[2].lighting, fixture.evening)
    Assert.equal(frames[3].lighting, fixture.evening)
    fixture.sceneRuntime.fieldTimeSeconds = 21
    redraw()
    Assert.equal(selectCalls, 1, "the same half-second bucket performs no rescan")
    Assert.equal(frames[4].lighting, fixture.evening)
    fixture.sceneRuntime.fieldTimeSeconds = 22
    redraw()
    Assert.equal(selectCalls, 2, "the next half-second bucket rescans exactly once")
    Assert.equal(frames[5].lighting, fixture.evening)
    fixture.sceneRuntime.lighting = { records = fixture.sceneRuntime.lighting.records }
    redraw()
    Assert.equal(selectCalls, 3, "a replaced profile identity rescans exactly once")
    Assert.equal(frames[6].lighting, fixture.evening)
  end)
  FieldLightProfile.select = originalSelect
  if not ok then
    error(err, 0)
  end
end

-- A trusted descriptor lets repeated draws reuse their opaque stage keys:
-- unchanged world, camera, and environment keep every key, an actor
-- revision change invalidates only the sprite stage, and a fog change
-- invalidates resolve and sprite while the world key survives.
function T.trusted_descriptor_reuses_stage_keys_until_inputs_change()
  local frames = {}
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      frames[#frames + 1] = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fieldRenderer = FieldRenderer.new({ gxRenderer = fakeRenderer })
  local view = Matrix4.identity()
  local worldProjection = Matrix4.identity()
  local billboardProjection = Matrix4.identity()
  local camera = {
    zoom = 1,
    view = function()
      return view
    end,
    projection = function()
      return worldProjection
    end,
    billboardProjection = function()
      return billboardProjection
    end,
  }
  local wall = {
    alphaClass = "opaque",
    center = { 0, 0, 0 },
    transform = view,
  }
  local sprite = {
    alphaClass = "opaque",
    center = { 0, 0, 0 },
    transform = view,
    renderRevision = 1,
  }
  local sceneToken = {}
  local lane = { identity = sceneToken, renderRevision = 1, membershipRevision = 1 }
  local retentionInput = { lanes = { lane } }
  local function lightingRecord(endHalfSeconds, diffuseRgb555)
    return {
      endHalfSeconds = endHalfSeconds,
      lights = {
        { enabled = true, colorRgb555 = diffuseRgb555, vectorFx12 = { 0, 0, -4096 } },
        { enabled = false, colorRgb555 = 0, vectorFx12 = { 0, 0, 0 } },
        { enabled = false, colorRgb555 = 0, vectorFx12 = { 0, 0, 0 } },
        { enabled = false, colorRgb555 = 0, vectorFx12 = { 0, 0, 0 } },
      },
      diffuseRgb555 = diffuseRgb555,
      ambientRgb555 = 0,
      specularRgb555 = 0,
      emissionRgb555 = 0,
    }
  end
  local morning = lightingRecord(10, 1)
  local evening = lightingRecord(43200, 2)
  local fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = {} }
  local sceneRuntime = {
    lighting = { records = { morning, evening } },
    fieldTimeSeconds = 20,
    edgeColors = { [0] = 0 },
    fog = fog,
  }
  local viewport = { worldViewport = { x = 0, y = 0, width = 1, height = 1 } }
  local function drawWorld()
    fieldRenderer:draw(
      sceneRuntime,
      camera,
      { { wall } },
      { sprite },
      viewport,
      0,
      3,
      nil,
      nil,
      nil,
      retentionInput
    )
  end
  drawWorld()
  local first = assert(frames[1].retention, "a trusted descriptor publishes stage keys")
  local firstGeometry, firstResolve, firstSprite = first.geometryKey, first.resolveKey, first.spriteKey
  Assert.notNil(firstGeometry, "a trusted world publishes its geometry key")
  Assert.notNil(firstResolve, "a trusted world publishes its resolve key")
  Assert.notNil(firstSprite, "trusted sprites publish their sprite key")
  drawWorld()
  local second = assert(frames[2].retention, "the repeated draw still publishes stage keys")
  Assert.isTrue(second.geometryKey == firstGeometry, "unchanged world inputs reuse the geometry key")
  Assert.isTrue(second.resolveKey == firstResolve, "unchanged environment reuses the resolve key")
  Assert.isTrue(second.spriteKey == firstSprite, "unchanged sprites reuse the sprite key")
  sprite.renderRevision = 2
  drawWorld()
  local moved = assert(frames[3].retention, "the actor move still publishes stage keys")
  Assert.isTrue(moved.geometryKey == firstGeometry, "an actor move never redraws world geometry")
  Assert.isTrue(moved.resolveKey == firstResolve, "an actor move never re-resolves the world")
  Assert.isTrue(
    moved.spriteKey ~= firstSprite,
    "an actor revision change invalidates only the sprite stage"
  )
  sceneRuntime.fog = { enabled = true, color = 1, offset = 0, slope = 0, alpha = 0, table = {} }
  drawWorld()
  local fogged = assert(frames[4].retention, "the fog change still publishes stage keys")
  Assert.isTrue(fogged.geometryKey == firstGeometry, "a fog change never redraws world geometry")
  Assert.isTrue(fogged.resolveKey ~= firstResolve, "a fog change re-resolves the world")
  Assert.isTrue(fogged.spriteKey ~= moved.spriteKey, "a fog change invalidates the sprite stage")
  sceneRuntime.fieldTimeSeconds = 18
  drawWorld()
  local relit = assert(frames[5].retention, "the lighting change still publishes stage keys")
  Assert.isTrue(relit.geometryKey ~= firstGeometry, "a lighting change redraws world geometry")
  Assert.isTrue(relit.resolveKey ~= fogged.resolveKey, "a lighting change re-resolves the world")
  Assert.isTrue(relit.spriteKey ~= fogged.spriteKey, "a lighting change invalidates the sprite stage")
end

-- A nonempty lane without a trustworthy revision disables every stage key
-- instead of claiming reuse, while an empty volatile lane stays stable.
function T.volatile_world_lane_disables_stage_reuse()
  local frames = {}
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      frames[#frames + 1] = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fieldRenderer = FieldRenderer.new({ gxRenderer = fakeRenderer })
  local view = Matrix4.identity()
  local camera = {
    zoom = 1,
    view = function()
      return view
    end,
    projection = function()
      return view
    end,
    billboardProjection = function()
      return view
    end,
  }
  local sceneRuntime = {
    edgeColors = { [0] = 0 },
    fog = { enabled = false },
  }
  local viewport = { worldViewport = { x = 0, y = 0, width = 1, height = 1 } }
  local volatile = { alphaClass = "opaque", center = { 0, 0, 0 }, transform = view }
  fieldRenderer:draw(
    sceneRuntime,
    camera,
    { { volatile } },
    nil,
    viewport,
    0,
    nil,
    nil,
    nil,
    nil,
    { lanes = { { volatile = true } } }
  )
  local retention = frames[1].retention
  Assert.isTrue(
    retention == nil
      or (retention.geometryKey == nil and retention.resolveKey == nil and retention.spriteKey == nil),
    "an unknown world lane publishes no reusable stage key"
  )
end

-- The lighthouse light switch replaces the environment's lighting table
-- with the second-dungeon profile mid-visit: the renderer reselects under
-- the new profile at the unchanged time, and a fresh environment (the next
-- map visit) selects the default profile again.
function T.the_second_dungeon_switch_reselects_lighting_and_a_fresh_environment_resets_it()
  local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
  local frames = {}
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      frames[#frames + 1] = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fixture = fixtureDraw(fakeRenderer)
  local lit = lightingRecord(43200, 99)
  fixture.sceneRuntime.lighting.secondDungeonRecords = { lit }
  local function redraw(environment)
    fixture.fieldRenderer:draw(
      environment,
      fixture.camera,
      { { fixture.ordinaryItem, fixture.fieldEffectItem } },
      { fixture.spriteItem },
      { worldViewport = { x = 0, y = 0, width = 1, height = 1 } },
      0,
      3
    )
  end
  Assert.equal(frames[#frames].lighting, fixture.evening, "the visit starts under the default profile")
  Assert.isTrue(FieldMapLoader.switchToSecondDungeonLighting(fixture.sceneRuntime))
  redraw(fixture.sceneRuntime)
  Assert.equal(frames[#frames].lighting, lit, "the switched profile's record is selected at the same time")
  local fresh = {
    lighting = { records = { lightingRecord(10, 1), fixture.evening } },
    fieldTimeSeconds = fixture.sceneRuntime.fieldTimeSeconds,
    edgeColors = fixture.sceneRuntime.edgeColors,
    fog = fixture.sceneRuntime.fog,
  }
  redraw(fresh)
  Assert.equal(frames[#frames].lighting, fixture.evening, "a fresh map environment restores the default selection")
end

-- Draws without a descriptor keep the legacy contract: no stage keys are
-- published and the backend still receives every frame.
function T.draw_without_a_descriptor_publishes_no_stage_keys()
  local frames = {}
  local fakeRenderer = {
    stats = {},
    draw = function(_, frame)
      frames[#frames + 1] = frame
    end,
    presentedSpriteFacts = function()
      return {}
    end,
    release = function() end,
  }
  local fixture = fixtureDraw(fakeRenderer)
  fixture.fieldRenderer:draw(
    fixture.sceneRuntime,
    fixture.camera,
    { { fixture.ordinaryItem } },
    { fixture.spriteItem },
    { worldViewport = { x = 0, y = 0, width = 1, height = 1 } },
    0,
    3
  )
  Assert.isNil(frames[2].retention, "standalone draws stay conservative and publish no stage keys")
end

return { tests = T }
