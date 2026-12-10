local Assert = require("tests.support.Assert")
local ApricornTreePresentation = require("game.hgss.src.apricorn.ApricornTreePresentation")

local T = {}

local function apricornAssets()
  return {
    depletedTreeSpriteId = 898,
    treeSpriteIdByKey = {
      RED_APRICORN = 901,
      YLW_APRICORN = 902,
      BLU_APRICORN = 903,
      GRN_APRICORN = 904,
      PNK_APRICORN = 905,
      WHT_APRICORN = 906,
      BLK_APRICORN = 907,
    },
    fruitSpriteIdByKey = {
      RED_APRICORN = 911,
      YLW_APRICORN = 912,
      BLU_APRICORN = 913,
      GRN_APRICORN = 914,
      PNK_APRICORN = 915,
      WHT_APRICORN = 916,
      BLK_APRICORN = 917,
    },
  }
end

local function treeActor()
  return {
    actorId = "map:34:object:2",
    spriteId = 266,
    sourceEvent = {
      spriteId = 266,
      apricorn = { treeIndex = 6, apricornKey = "GRN_APRICORN" },
    },
    getWorldPosition = function()
      return { x = 2, y = 1, z = 3 }
    end,
    presentationState = function()
      return { gesturePose = nil }
    end,
  }
end

function T.uses_source_ripe_and_depleted_tree_sprites()
  local available = true
  local actor = treeActor()
  local presentation = ApricornTreePresentation.new({
    actors = {
      heldActors = function()
        return { actor }
      end,
    },
    runtimeMap = { mapId = 1 },
    actorConfig = { apricorn = apricornAssets() },
    martService = {
      treeAvailable = function(_, treeIndex)
        Assert.equal(treeIndex, 6)
        return available
      end,
    },
  })

  Assert.equal(presentation:spriteIdForTree(actor), 904)
  available = false
  Assert.equal(presentation:spriteIdForTree(actor), 898)

  local spriteIds = {}
  presentation:collectSpriteIds(spriteIds)
  Assert.isTrue(spriteIds[898], "the generated depleted-tree sprite is prepared")
  Assert.isTrue(spriteIds[904], "the ripe-tree sprite stays prepared so the midnight swap needs no load")
  Assert.isNil(spriteIds[262], "the presentation does not embed a source sprite ID")
end

-- A depleted tree on a held neighbor draws once that neighbor is crossed into,
-- so its generated sprite is prepared with the active map's.
function T.depleted_neighbor_trees_prepare_their_sprite_ahead_of_the_crossing()
  local neighborTree = treeActor()
  local presentation = ApricornTreePresentation.new({
    actors = {
      heldActors = function()
        return { neighborTree }
      end,
    },
    runtimeMap = { mapId = 1 },
    actorConfig = { apricorn = apricornAssets() },
    martService = {
      treeAvailable = function()
        return false
      end,
    },
  })
  local spriteIds = {}
  presentation:collectSpriteIds(spriteIds)
  Assert.isTrue(spriteIds[898], "a held neighbor's depleted tree is prepared")
end

function T.draws_the_color_fruit_along_the_source_jump_curve()
  local presentation = ApricornTreePresentation.new({
    actorConfig = { apricorn = apricornAssets() },
    actors = {
      getActor = function(_, actorId)
        Assert.equal(actorId, "map:34:object:2")
        return treeActor()
      end,
    },
    player = { facing = "north" },
  })
  presentation:spawnFruit("map:34:object:2", "GRN_APRICORN")
  -- The source creates its fruit invisible and reveals it only when the jump
  -- starts, so the expel interval draws no fruit at the tree.
  Assert.isNil(presentation:drawRecord(), "the expelled fruit stays hidden until its jump starts")

  presentation:advanceFruit(0)
  local fruit = assert(presentation:drawRecord())
  Assert.equal(fruit.spriteId, 914)
  Assert.equal(fruit.world.x, 2)
  Assert.equal(fruit.world.y, 2)
  Assert.equal(fruit.world.z, 3 + 1 / 16)

  presentation:clearFruit()
  Assert.isNil(presentation:drawRecord())
end

function T.animation_sprites_cover_the_shake_the_depleted_tree_and_the_fruit()
  local presentation = ApricornTreePresentation.new({
    actorConfig = { apricorn = apricornAssets() },
    actors = {
      getActor = function(_, actorId)
        Assert.equal(actorId, "map:34:object:2")
        return treeActor()
      end,
    },
    playerAvatar = {
      spriteIdForState = function(_, name)
        Assert.equal(name, "apricorn_shake")
        return 555
      end,
    },
  })
  Assert.deepEqual(
    presentation:animationSpriteIds("map:34:object:2"),
    { 555, 898, 914 },
    "every visual the shake presents is enrolled before the interaction starts"
  )
end

function T.animation_readiness_asks_the_presentation_owner_for_the_shake_sprites()
  local requested
  local ready = false
  local presentation = ApricornTreePresentation.new({
    actorConfig = { apricorn = apricornAssets() },
    actors = {
      getActor = function()
        return treeActor()
      end,
    },
    playerAvatar = {
      spriteIdForState = function()
        return 555
      end,
    },
    actorPresentation = {
      requestSprites = function(_, spriteIds)
        requested = spriteIds
        return ready
      end,
    },
  })
  Assert.isFalse(presentation:animationReady("map:34:object:2"), "pending shake assets hold the interaction")
  Assert.deepEqual(requested, { 555, 898, 914 })
  ready = true
  Assert.isTrue(presentation:animationReady("map:34:object:2"), "prepared shake assets release the interaction")
end

-- The retail tree object spawns its sparkle when a depleted tree regrows
-- while its billboard is on screen; a tree first seen ripe, or regrowing
-- off screen, plays nothing.
function T.midnight_regrowth_sparks_only_for_a_tree_that_flips_on_screen()
  local available = false
  local resident = true
  local emits = {}
  local actor = treeActor()
  actor.isResident = function()
    return resident
  end
  local presentation = ApricornTreePresentation.new({
    actorConfig = { apricorn = apricornAssets() },
    actors = {
      heldActors = function()
        return { actor }
      end,
      getPosition = function(_, actorId)
        Assert.equal(actorId, "map:34:object:2")
        return { fieldX = 5, fieldZ = 7, worldY = 1.5 }
      end,
    },
    martService = {
      treeAvailable = function()
        return available
      end,
    },
    fieldTerrainEffectController = {
      emit = function(_, response)
        emits[#emits + 1] = response
      end,
    },
  })

  presentation:syncRegrowth()
  Assert.equal(#emits, 0, "first sight of a depleted tree plays no sparkle")

  available = true
  presentation:syncRegrowth()
  Assert.equal(#emits, 1, "the midnight flip to ripe sparks exactly once")
  Assert.equal(emits[1].kind, "apricorn_regrowth")
  Assert.equal(emits[1].fieldX, 5)
  Assert.equal(emits[1].fieldZ, 7)
  Assert.equal(emits[1].worldY, 1.5)

  presentation:syncRegrowth()
  Assert.equal(#emits, 1, "a ripe tree does not spark again on the next sync")

  available = false
  presentation:syncRegrowth()
  Assert.equal(#emits, 1, "harvest depletion never sparks")

  resident = false
  available = true
  presentation:syncRegrowth()
  Assert.equal(#emits, 1, "a tree regrowing off screen does not spark")

  resident = true
  presentation:syncRegrowth()
  Assert.equal(#emits, 1, "crossing to an already regrown tree does not spark late")
end

return { tests = T }
