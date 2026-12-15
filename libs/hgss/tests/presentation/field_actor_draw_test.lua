-- Draw-item tests for the actor billboard submission: the world placement and
-- the source Y anchor land in the billboard base, the ROM's polygon state rides
-- on the item, the selected pose picks its own frame mesh, and a record whose
-- visual or frame is absent is fatal rather than skipped.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldActorDraw = require("libs.hgss.src.presentation.FieldActorDraw")
local FieldActorFixture = require("tests.support.FieldActorFixture")

local T = {}

local function throwsCode(code, fn)
  local err = Assert.throws(fn)
  Assert.isTrue(Errors.is(err), "expected a structured error, got " .. tostring(err))
  Assert.equal(err.code, code, "expected " .. code .. ", got " .. Errors.format(err))
end

local function entry(spriteId, opts)
  local visual = FieldActorFixture.visual(spriteId, opts)
  local meshes = {}
  for index = 1, visual.render.frameCount do
    meshes[index] = { frameIndex = index }
  end
  return {
    spriteId = spriteId,
    visual = visual,
    image = { id = spriteId },
    meshes = meshes,
    billboardScales = { [visual.render.geometry] = { 1, 1, 1 } },
  }
end

local function record(overrides)
  local base = {
    actorId = "map:61:object:0",
    spriteId = 99,
    world = { x = 3, y = 1.5, z = -4 },
    facing = "south",
    pose = "idle",
    poseTick = 0,
    visible = true,
  }
  for key, value in pairs(overrides or {}) do
    base[key] = value
  end
  return base
end

-- Convert an entry's visual to a static model: the surgery every static-model
-- test needs. `makeParts(render)` optionally supplies the part list before the
-- shared render fields are cleared.
local function staticModelEntry(spriteId, makeParts)
  local asset = entry(spriteId, { frameCount = 1 })
  local render = asset.visual.render
  render.kind = "staticModel"
  render.geometry.baseTransform = nil
  render.geometry.anchorTiles = { x = 0, y = 0, z = 0 }
  render.parts = makeParts and makeParts(render)
    or {
      {
        geometry = render.geometry,
        polygon = render.polygon,
        alphaClass = render.alphaClass,
      },
    }
  render.geometry, render.polygon, render.alphaClass = nil, nil, nil
  return asset
end

local function reflectingEntry(spriteId)
  local asset = entry(spriteId, { reflection = true })
  local render = asset.visual.render
  for index = 1, render.frameCount do
    asset.meshes[render.frameCount + index] = { reflectedFrame = index }
  end
  asset.billboardScales[render.reflection.geometry] = { 1, 1, 1 }
  return asset
end

-- A reflection record draws the posed frame on the reflection geometry at the
-- owner's placement: no loader anchor or facing shift, the reflection's own
-- polygon state and model-space center, and its rippling X scale.
function T.a_reflection_draws_the_posed_frame_on_the_reflection_geometry()
  local asset = reflectingEntry(99)
  local reflection = asset.visual.render.reflection
  local item = FieldActorDraw.item(
    record({ facing = "west", reflection = { scaleX = 1.0625 }, world = { x = 3, y = 0.5, z = -4.5 } }),
    asset
  )
  Assert.equal(item.mesh.reflectedFrame, 3, "west's idle frame, reflected")
  Assert.equal(item.billboardBase[13], 3)
  Assert.equal(item.billboardBase[14], 0.5, "the reflection carries no loader anchor")
  Assert.equal(item.billboardBase[15], -4.5)
  Assert.near(item.billboardScale[1], 1.0625, 1e-12, "the ripple scales X")
  Assert.equal(item.billboardScale[2], 1)
  Assert.equal(item.bounds, reflection.geometry.bounds)
  Assert.equal(item.center, reflection.geometry.center, "the reflection hangs below its origin")
  Assert.isTrue(item.billboardProjection, "a reflection is a billboard")
  Assert.equal(item.alphaClass, reflection.alphaClass)

  local actor = FieldActorDraw.item(record({ facing = "west" }), asset)
  Assert.equal(actor.mesh.frameIndex, 3, "the actor itself keeps its own frame mesh")
  Assert.near(actor.billboardBase[14], 1.5 + 6 / 16, 1e-9)

  Assert.throws(function()
    FieldActorDraw.item(
      record({ facing = "west", reflection = { scaleX = math.huge }, world = { x = 3, y = 0.5, z = -4.5 } }),
      asset
    )
  end, "an infinite reflection ripple scale is rejected")
end

function T.places_the_billboard_at_the_world_position_plus_the_source_anchor()
  local item = FieldActorDraw.item(record(), entry(99))
  Assert.equal(item.billboardBase[13], 3)
  Assert.near(
    item.billboardBase[14],
    1.5 + 6 / 16,
    1e-9,
    "the loader's six-model-unit Y offset is applied in tiles, not baked into the atlas"
  )
  Assert.equal(item.billboardBase[15], -4)
  Assert.deepEqual(item.billboardCenter, { 3, 1.5 + 6 / 16, -4 })
  Assert.deepEqual(item.billboardScale, { 1, 1, 1 })
  Assert.isTrue(item.transform == item.billboardBase, "the base placement remains available to the item")
  Assert.deepEqual(item.modelNormal, { 1, 0, 0, 0, 1, 0, 0, 0, 1 })
  local nextItem = FieldActorDraw.item(record(), entry(99))
  Assert.equal(item.modelNormal, nextItem.modelNormal, "ordinary actor billboards share one identity normal")
end

-- Animated mon visuals shift their drawn position by their facing's
-- offset; a held offset facing pins the shift while the drawn facing turns.
function T.pokemon_billboards_shift_by_their_facing_offset()
  local pokemon = entry(99)
  pokemon.visual.idlePresentation = {
    mode = "animated",
    cadence = 1,
    facingOffsets = {
      north = { x = 0, z = 1 / 16 },
      south = { x = 0, z = -1 / 16 },
      west = { x = 10 / 16, z = 0 },
      east = { x = -10 / 16, z = 0 },
    },
  }
  local west = FieldActorDraw.item(record({ facing = "west" }), pokemon)
  Assert.near(west.billboardBase[13], 3 + 10 / 16, 1e-9)
  Assert.near(west.billboardBase[15], -4, 1e-9)
  local north = FieldActorDraw.item(record({ facing = "north" }), pokemon)
  Assert.near(north.billboardBase[13], 3, 1e-9)
  Assert.near(north.billboardBase[15], -4 + 1 / 16, 1e-9)
  local held = FieldActorDraw.item(record({ facing = "north", heldOffsetFacing = "east" }), pokemon)
  Assert.near(held.billboardBase[13], 3 - 10 / 16, 1e-9, "the held facing owns the shift")
  Assert.near(held.billboardBase[15], -4, 1e-9)
  local ordinary = FieldActorDraw.item(record({ facing = "west" }), entry(99))
  Assert.equal(ordinary.billboardBase[13], 3, "ordinary actors keep their anchor in every facing")
end

-- Actor billboards draw through the depth-biased billboard projection while
-- static models keep the world projection (see FieldCamera:billboardProjection).
function T.billboard_actors_select_the_field_billboard_projection()
  local item = FieldActorDraw.item(record(), entry(99))
  Assert.isTrue(item.billboardProjection)
end

function T.billboards_forward_and_reuse_the_geometry_bounds_reference()
  local asset = entry(99)
  local storage = { items = {}, actorSlots = {}, generation = 0 } --[[@as FieldActorDrawStorage]]
  local records = { record() }
  local items = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  local item, bounds = items[1], asset.visual.render.geometry.bounds

  Assert.equal(item.bounds, bounds, "dirty projection reads the validated geometry bounds directly")
  records[1].world.x = 7
  local reused = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.isTrue(reused[1] == item, "the actor keeps its retained item skeleton")
  Assert.equal(reused[1].bounds, bounds, "reuse keeps the immutable geometry bounds reference")

  local static = staticModelEntry(99)
  local staticItems = FieldActorDraw.itemsInto(records, function()
    return static
  end, storage)
  Assert.isNil(staticItems[1].bounds, "a static-model item does not carry billboard bounds")
end

function T.a_map_scoped_fog_gate_overrides_actor_items_without_mutating_assets()
  local asset = entry(99)
  local storage = { items = {}, actorSlots = {}, generation = 0 } --[[@as FieldActorDrawStorage]]
  local records = { record() }
  local ordinary = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.isTrue(ordinary[1].fogEnabled, "the generated actor gate is the default")
  local exempt = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage, { fogEnabled = false })
  Assert.isFalse(exempt[1].fogEnabled, "the gym-scoped actor draw gate disables fog")
  Assert.isTrue(asset.visual.render.polygon.fogEnabled, "the generated asset remains immutable")
  local restored = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.isTrue(restored[1].fogEnabled, "leaving the gym restores the generated gate")
  local fogless = entry(100)
  fogless.visual.render.polygon.fogEnabled = false
  local foglessItems = FieldActorDraw.itemsInto(records, function()
    return fogless
  end, storage)
  Assert.isFalse(foglessItems[1].fogEnabled, "a fog-exempt source polygon stays exempt without an override")
end

function T.static_model_actors_keep_the_world_projection()
  local item = FieldActorDraw.item(record({ spriteId = 183, facing = "north" }), staticModelEntry(183))
  Assert.isFalse(item.billboardProjection)
end

function T.places_a_static_model_without_a_billboard_transform()
  local item = FieldActorDraw.item(record({ spriteId = 183, facing = "north" }), staticModelEntry(183))
  Assert.isNil(item.billboardBase)
  Assert.equal(item.transform[13], 3)
  Assert.equal(item.transform[14], 1.5)
  Assert.equal(item.transform[15], -4)
  Assert.deepEqual(item.modelNormal, { 1, 0, 0, 0, 1, 0, 0, 0, 1 })
end

function T.emits_every_static_model_part_with_its_own_material()
  local asset = staticModelEntry(183, function(render)
    return {
      { geometry = render.geometry, polygon = render.polygon, alphaClass = "opaque", textured = true },
      { geometry = render.geometry, polygon = render.polygon, alphaClass = "translucent", textured = false },
    }
  end)
  asset.meshes[2] = { frameIndex = 2 }

  local items = FieldActorDraw.items({ record({ spriteId = 183 }) }, function()
    return asset
  end)
  Assert.equal(#items, 2)
  Assert.equal(items[1].material.image, asset.image)
  Assert.isNil(items[2].material.image)
  Assert.equal(items[2].alphaClass, "translucent")
  Assert.isNil(items[1].material.palette, "eager actor atlases bind no palette")
  Assert.isNil(items[1].material.indexed, "eager actor atlases never flag indexed sampling")
  Assert.equal(items[1].modelNormal, items[2].modelNormal, "translation-only static-model parts share one normal")
  Assert.isNil(
    items[1].submissionIndex,
    "actor items carry no submission numbers; ordered-part traversal owns submission order"
  )
  Assert.isNil(items[2].submissionIndex)
end

function T.indexed_atlas_borrows_bind_their_exact_palette_on_the_material()
  local asset = entry(99)
  local palette = { id = "actor-palette" }
  asset.imageLease = { image = asset.image, palette = palette, kind = "r8" }
  local item = FieldActorDraw.item(record(), asset)
  Assert.equal(item.material.image, asset.image, "the billboard material keeps its borrowed image")
  Assert.equal(item.material.palette, palette, "indexed actor atlases bind their exact palette")
  Assert.isTrue(item.material.indexed, "indexed actor atlases flag the shared sampler")
  local straight = entry(99)
  straight.imageLease = { image = straight.image, palette = { id = "actor-palette" }, kind = "rgba8" }
  local straightItem = FieldActorDraw.item(record(), straight)
  Assert.isNil(straightItem.material.palette, "straight borrows bind no palette")
  Assert.isNil(straightItem.material.indexed, "straight borrows never flag indexed sampling")
end

function T.carries_the_source_polygon_state()
  local item = FieldActorDraw.item(record(), entry(99))
  Assert.equal(item.alphaClass, "cutout")
  Assert.equal(item.cullMode, "back")
  Assert.equal(item.polygonMode, "modulation")
  Assert.equal(item.polygonId, 0, "actor polygons carry the material's own id into edge marking")
  Assert.near(item.polygonAlpha, 1, 1e-9, "a 5-bit polygon alpha of 31 is fully opaque")
  Assert.equal(item.lightMask, 1)
  Assert.isFalse(item.depthEqual)
end

function T.billboards_forward_declared_alpha_classes_to_the_render_queue()
  for _, alphaClass in ipairs({ "translucent", "mixed", "wireframe" }) do
    local visualEntry = entry(99)
    visualEntry.visual.render.alphaClass = alphaClass
    local item = FieldActorDraw.item(record(), visualEntry)
    Assert.equal(item.alphaClass, alphaClass, "the billboard item carries the declared class unchanged")
    Assert.equal(item.material.alphaClass, alphaClass, "the billboard material carries the declared class unchanged")
    Assert.isTrue(item.billboardProjection, "a forwarded class never changes the projection")
  end

  local staticEntry = staticModelEntry(183, function(render)
    return {
      { geometry = render.geometry, polygon = render.polygon, alphaClass = "translucent", textured = false },
    }
  end)
  local item = FieldActorDraw.item(record({ spriteId = 183 }), staticEntry)
  Assert.isFalse(item.billboardProjection, "static-model parts remain world-rendered")
  Assert.equal(item.alphaClass, "translucent")
end

function T.selects_the_mesh_of_the_posed_frame()
  local idle = FieldActorDraw.item(record({ facing = "west" }), entry(99))
  Assert.equal(idle.frameIndex, 3)
  Assert.equal(idle.mesh.frameIndex, 3)

  local walking = FieldActorDraw.item(record({ facing = "west", pose = "walk", poseTick = 3 }), entry(99))
  Assert.equal(walking.frameIndex, 5, "the walk clock advances into the shared frame")
end

function T.items_skip_hidden_records()
  local assets = { [99] = entry(99), [29] = entry(29) }
  local items = FieldActorDraw.items({
    record(),
    record({ actorId = "map:61:object:1", spriteId = 29, visible = false }),
  }, function(spriteId)
    return assets[spriteId]
  end)
  Assert.equal(#items, 1)
  Assert.equal(items[1].actorId, "map:61:object:0")
end

function T.items_into_reuses_skeletons_clears_tail_and_keeps_shared_visuals_separate()
  local asset = entry(99)
  local storage = { items = {}, actorSlots = {}, generation = 0 } --[[@as FieldActorDrawStorage]]
  local records = {
    record({ actorId = "map:61:object:0" }),
    record({ actorId = "map:61:object:1", world = { x = 8, y = 1.5, z = -4 } }),
  }
  local items = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  local first, second = items[1], items[2]

  Assert.isTrue(first ~= second, "actors sharing a visual keep distinct item tables")
  Assert.isTrue(first.material ~= second.material, "actors sharing a visual keep distinct materials")
  Assert.notNil(second.billboardCenter)
  Assert.isTrue(first.billboardCenter ~= second.billboardCenter)
  Assert.equal(second.billboardCenter[1], 8)

  records[1].world.x = 9
  records[2].visible = false
  local fewer = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)

  Assert.isTrue(fewer == items, "the item array is reusable")
  Assert.isTrue(fewer[1] == first, "a live actor keeps its item skeleton")
  Assert.isNil(fewer[2], "removed actors do not remain in the reused tail")
  Assert.equal(fewer[1].billboardCenter[1], 9)
  Assert.equal(fewer[1].transform[13], 9)
  Assert.equal(second.billboardCenter[1], 8, "one actor update does not alias another actor")

  records[2].visible = true
  local restored = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.isTrue(restored[2] == second, "a hidden live actor keeps its item skeleton")
end

function T.a_record_without_a_resident_visual_is_fatal()
  throwsCode("ACTOR_DRAW_VISUAL_MISSING", function()
    FieldActorDraw.items({ record() }, function()
      return nil
    end)
  end)
end

function T.a_frame_the_visual_cannot_provide_is_fatal()
  local incomplete = entry(99)
  incomplete.meshes = { incomplete.meshes[1] }
  throwsCode("ACTOR_DRAW_FRAME_MISSING", function()
    FieldActorDraw.item(record({ facing = "east" }), incomplete)
  end)
end

function T.gesture_draw_selects_strict_clip_and_applies_fixed_offset_once()
  local visual = FieldActorFixture.visual(99, { frameCount = 16 })
  visual.gestures = {
    give = {
      pose = {
        frames = { { frameIndex = 13, ticks = 22 } },
        loop = false,
        durationTicks = 22,
      },
      displayOffset = { x = 0, y = 0, z = 1 / 32 },
    },
    nurse_bow = {
      pose = {
        frames = { { frameIndex = 9, ticks = 8 } },
        loop = false,
        durationTicks = 8,
      },
      displayOffset = { x = 0, y = 0, z = 0 },
    },
  }
  local asset = {
    spriteId = 99,
    visual = visual,
    image = { id = 99 },
    meshes = {},
    billboardScales = { [visual.render.geometry] = { 1, 1, 1 } },
  }
  for index = 1, visual.render.frameCount do
    asset.meshes[index] = { frameIndex = index }
  end
  local gestureRecord = record({ gesturePose = "give", gestureTick = 5 })
  local item = FieldActorDraw.item(gestureRecord, asset)
  Assert.equal(item.frameIndex, 13, "gesture selects its own frame")
  Assert.isFalse(item.poseFellBack, "strict gesture never falls back")
  Assert.near(item.billboardBase[15], -4 + 1 / 32 + 0, 1e-9, "fixed z offset applied before anchor")
  Assert.equal(item.billboardBase[13], 3, "fixed x offset not doubled")
  -- dynamic warp offset is already in record.world, not applied again
  local warpRecord = record({ world = { x = 3, y = 1.5 + 5, z = -4 }, gesturePose = nil })
  local warpItem = FieldActorDraw.item(warpRecord, asset)
  Assert.near(warpItem.billboardBase[14], 1.5 + 5 + 6 / 16, 1e-9, "dynamic Y offset stays in world, not doubled")
end

function T.per_record_scale_multiplies_the_billboard_without_touching_the_cached_base()
  local asset = entry(99)
  asset.billboardScales[asset.visual.render.geometry] = { 2, 4, 8 }
  local scaled = FieldActorDraw.item(record({ presentationScale = 0.25 }), asset)
  Assert.deepEqual(scaled.billboardScale, { 0.5, 1, 2 }, "the item scale is the cached base times the record scalar")
  Assert.deepEqual(
    asset.billboardScales[asset.visual.render.geometry],
    { 2, 4, 8 },
    "applying a record scale never mutates the resident cached base"
  )
  local identity = FieldActorDraw.item(record(), asset)
  Assert.deepEqual(identity.billboardScale, { 2, 4, 8 }, "a record without a scale keeps the cached base")
end

function T.per_record_palette_fade_uses_the_white_source_target_without_touching_shared_art()
  local asset = entry(99)
  local item = FieldActorDraw.item(record({ presentationPaletteFade = 8 }), asset)
  Assert.deepEqual(item.material.paletteFadeColor, { 1, 1, 1 })
  Assert.equal(item.material.paletteFadeAmount, 8)
  local ordinary = FieldActorDraw.item(record(), asset)
  Assert.equal(ordinary.material.paletteFadeAmount, 0)
  Assert.deepEqual(ordinary.material.paletteFadeColor, { 1, 1, 1 })
  Assert.isTrue(item.material ~= ordinary.material, "each actor draw owns its mutable fade record")
end

function T.scaled_actors_sharing_one_visual_keep_independent_scales()
  local asset = entry(99)
  local storage = { items = {}, actorSlots = {}, generation = 0 } --[[@as FieldActorDrawStorage]]
  local records = {
    record({ actorId = "map:61:object:0", presentationScale = 0.5 }),
    record({ actorId = "map:61:object:1", presentationScale = 1 }),
  }
  local items = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.equal(#items, 2)
  Assert.deepEqual(items[1].billboardScale, { 0.5, 0.5, 0.5 })
  Assert.deepEqual(items[2].billboardScale, { 1, 1, 1 })
  Assert.isTrue(items[1].billboardScale ~= items[2].billboardScale, "scaled items never alias one shared vector")
  Assert.isTrue(
    items[1].billboardScale ~= asset.billboardScales[asset.visual.render.geometry],
    "a scaled item never aliases the cached base"
  )
  Assert.deepEqual(
    asset.billboardScales[asset.visual.render.geometry],
    { 1, 1, 1 },
    "sharing a visual never mutates the cached base"
  )
  records[1].presentationScale = 1
  local rescaled = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.deepEqual(rescaled[1].billboardScale, { 1, 1, 1 }, "one actor update does not leak into another actor")
  Assert.deepEqual(rescaled[2].billboardScale, { 1, 1, 1 })
end

function T.negative_and_zero_scales_share_one_visual_with_independent_items()
  local asset = entry(99)
  local storage = { items = {}, actorSlots = {}, generation = 0 } --[[@as FieldActorDrawStorage]]
  local records = {
    record({ actorId = "map:61:object:0", presentationScale = -1 }),
    record({ actorId = "map:61:object:1", presentationScale = 0 }),
  }
  local items = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.equal(#items, 2)
  Assert.deepEqual(items[1].billboardScale, { -1, -1, -1 }, "a mirrored record negates the cached base")
  Assert.deepEqual(items[2].billboardScale, { 0, 0, 0 }, "a zero record collapses the cached base")
  Assert.isTrue(items[1].billboardScale ~= items[2].billboardScale, "opposite scales never alias one vector")
  Assert.isTrue(
    items[1].billboardScale ~= asset.billboardScales[asset.visual.render.geometry],
    "a scaled item never aliases the cached base"
  )
  Assert.deepEqual(
    asset.billboardScales[asset.visual.render.geometry],
    { 1, 1, 1 },
    "sharing a visual never mutates the cached base"
  )
end

function T.non_finite_record_scale_is_fatal()
  for _, scale in ipairs({ 0 / 0, math.huge, -math.huge }) do
    local err = Assert.throws(function()
      FieldActorDraw.item(record({ presentationScale = scale }), entry(99))
    end)
    Assert.notNil(err, "scale " .. tostring(scale) .. " must fail loudly")
  end
end

function T.retained_slots_share_immutable_templates_but_keep_mutable_values_separate()
  local asset = reflectingEntry(99)
  local storage = { items = {}, actorSlots = {}, generation = 0 } --[[@as FieldActorDrawStorage]]
  local records = {
    record({ actorId = "map:61:object:0", spriteId = 99 }),
    record({ actorId = "map:61:object:1", spriteId = 99, world = { x = 8, y = 1.5, z = -4 } }),
  }
  local items = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.equal(#items, 2)
  Assert.notNil(items[1].renderRevision, "draw items carry a retained revision")
  Assert.equal(items[1].renderRevision, items[2].renderRevision, "fresh siblings start at one revision")
  local firstRevision = items[1].renderRevision
  local unchanged = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.isTrue(unchanged[1] == items[1])
  Assert.equal(unchanged[1].renderRevision, firstRevision, "an unchanged draw keeps its revision")
  Assert.equal(unchanged[2].renderRevision, firstRevision)
  records[1].world.x = 9
  records[1].presentationScale = 0.5
  local moved = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  Assert.isTrue(moved[1] == items[1])
  local movedRevision = moved[1].renderRevision
  Assert.isTrue(movedRevision ~= firstRevision, "a changed actor advances only its own revision")
  Assert.equal(moved[2].renderRevision, firstRevision, "the untouched sibling keeps its revision")
  Assert.equal(moved[2].billboardCenter[1], 8)
  records[1].presentationPaletteFade = 8
  local faded = FieldActorDraw.itemsInto(records, function()
    return asset
  end, storage)
  local fadedRevision = faded[1].renderRevision
  Assert.isTrue(fadedRevision ~= movedRevision, "a fade change advances the revision")
  local replacement = {
    spriteId = 99,
    visual = asset.visual,
    image = asset.image,
    imageLease = asset.imageLease,
    meshes = asset.meshes,
    billboardScales = asset.billboardScales,
  }
  local replaced = FieldActorDraw.itemsInto(records, function()
    return replacement
  end, storage)
  Assert.isTrue(replaced[1].renderRevision ~= fadedRevision, "a replaced entry advances the revision")
  Assert.equal(replaced[1].mesh, replacement.meshes[replaced[1].frameIndex])
  records[1].visible = false
  local hidden = FieldActorDraw.itemsInto(records, function()
    return replacement
  end, storage)
  Assert.equal(#hidden, 1, "a hidden actor leaves no submission but keeps its slot")
  records[1].visible = true
  local shown = FieldActorDraw.itemsInto(records, function()
    return replacement
  end, storage)
  Assert.equal(#shown, 2)
  Assert.isTrue(shown[1] == replaced[1], "a hidden live actor keeps its item skeleton")
end

function T.missing_gesture_clip_in_draw_is_fatal_and_warp_needs_no_clip()
  local visual = FieldActorFixture.visual(99, { frameCount = 8 })
  visual.gestures = {}
  local asset = {
    spriteId = 99,
    visual = visual,
    image = { id = 99 },
    meshes = {},
    billboardScales = { [visual.render.geometry] = { 1, 1, 1 } },
  }
  for index = 1, visual.render.frameCount do
    asset.meshes[index] = { frameIndex = index }
  end
  throwsCode("ACTOR_POSE_MISSING", function()
    FieldActorDraw.item(record({ gesturePose = "give", gestureTick = 0 }), asset)
  end)
  -- warp works without clip
  local warpOk = FieldActorDraw.item(record({ world = { x = 3, y = 6.5, z = -4 } }), asset)
  Assert.equal(warpOk.frameIndex, 2, "warp uses regular idle frame")
end

return { tests = T }
