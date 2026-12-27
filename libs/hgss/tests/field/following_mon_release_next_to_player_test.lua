-- FollowMonReleaseNextToPlayer at component scope (retail ROM script
-- command 606): with an active follower permitted on the current map, the
-- partner lands on the player tile facing south, is hidden until the next
-- step, and arms the release-ball pending latch -- the retail command sets
-- both bits (FollowMon_SetReleaseBallPending /
-- FollowMon_SetHideUntilStepBit) around its move-to-player. MoveToPlayer
-- (607) shares the placement but leaves visibility alone. Without a
-- follower, or where the map forbids following, it reports false and
-- touches nothing. The
-- real FollowingMonController, the real FieldActorManager, and a live
-- player run here; only the party service is a scriptable fake at its
-- documented contract.

local Assert = require("tests.support.Assert")
local FieldActorManager = require("libs.hgss.src.actors.FieldActorManager")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FollowingMonController = require("libs.hgss.src.field.FollowingMonController")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local FieldActorFixture = require("tests.support.FieldActorFixture")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")

local T = {}

local POLICY = {
  variableSprites = { first = 101, last = 117, variableBase = 0x4020 },
}

local PLAYER_TILE = { fieldX = 6, fieldZ = 16 }

local function terrain()
  return TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
end

local function runtimeMap(mapId, followMode)
  return {
    mapId = mapId,
    mapSection = "test-section",
    mapSectionNativeId = 7,
    followMode = followMode or "ALLOW",
    coordinateOrigin = { x = 0, z = 0 },
    scene = {},
    fieldData = { events = { objects = {}, background = {}, warps = {}, coordinates = {} } },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function()
        return false
      end,
      getLocal = function()
        return { blocked = false, behavior = 0 }
      end,
    },
    terrain = terrain(),
    terrainDependencyHash = "test-terrain",
    fieldRegion = {},
    cameraType = 0,
    mapSymbol = "test-map",
    release = function() end,
    updateAnimated = function() end,
  }
end

local function fakeAssets(known)
  local assets = {
    references = {},
    knows = function(_, spriteId)
      return known[spriteId] == true
    end,
    acquire = function(self, spriteId)
      self.references[spriteId] = (self.references[spriteId] or 0) + 1
      return { spriteId = spriteId, visual = FieldActorFixture.visual(spriteId) }
    end,
    release = function(self, spriteId)
      local count = self.references[spriteId] or 0
      assert(count > 0, "unbalanced release of spriteId " .. spriteId)
      self.references[spriteId] = count - 1
    end,
  }
  return assets
end

local function service()
  return {
    _revision = 0,
    _slot = nil,
    _mons = {},
    partyRevision = function(self)
      return self._revision
    end,
    leadAliveSlot = function(self)
      return self._slot
    end,
    partyMon = function(self, slot)
      return self._mons[slot]
    end,
    setLead = function(self, slot, record)
      self._slot = slot
      if slot ~= nil then
        self._mons[slot] = record
      end
      self._revision = self._revision + 1
    end,
  }
end

local function mon()
  return {
    species = "CHIKORITA",
    form = 0,
    personality = 0x12345678,
    isEgg = false,
    condition = { status = 0, currentHp = 20 },
  }
end

local function world(followMode)
  local sourceMap = runtimeMap(61, followMode)
  local assets = fakeAssets({ [20153] = true, [20154] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  mgr:enterMap(sourceMap, FieldEventState.new())
  local playerRef = {}
  playerRef.current = FieldPlayer.new({
    currentMap = sourceMap,
    fieldX = PLAYER_TILE.fieldX,
    fieldZ = PLAYER_TILE.fieldZ,
    surfaceId = 0,
    facing = "south",
  })
  local svc = service()
  local catalog = CatalogFixture.makeCatalog()
  local controller = FollowingMonController.new({
    service = svc,
    catalog = catalog,
    actors = mgr,
    playerOf = function()
      return playerRef.current
    end,
    transition = {
      -- The production transition presents the follower emerging from its
      -- ball on start; the fake mirrors that outcome directly.
      start = function()
        local partnerId = mgr:partnerId()
        if partnerId ~= nil then
          mgr:show(partnerId)
        end
        return true
      end,
    },
  })
  return { manager = mgr, player = playerRef, service = svc, controller = controller, map = sourceMap }
end

local function installFollower(w, slot)
  w.service:setLead(slot, mon())
  for _ = 1, 4 do
    w.controller:update()
  end
  return assert(w.manager:partnerId(), "setup installs the partner from the party lead")
end

local function tickStationary(w, count)
  for _ = 1, count do
    w.controller:update()
  end
end

local function drainPlayerStep(w)
  for _ = 1, 12 do
    if w.player.current.motion ~= "idle" then
      w.player.current:updateFixed({})
    end
    w.controller:update()
  end
end

local function assertOnPlayerTile(w, partnerId, what)
  local position = w.manager:getPosition(partnerId)
  Assert.equal(position.fieldX, PLAYER_TILE.fieldX, what .. " keeps the player fieldX")
  Assert.equal(position.fieldZ, PLAYER_TILE.fieldZ, what .. " keeps the player fieldZ")
  local actor = assert(w.manager:getById(partnerId), "the release keeps the installed partner")
  Assert.equal(actor.facing, "south", what .. " faces the partner south")
end

-- Release and move share the permitted-placement contract: with an active
-- follower on an allowed map, both land the partner on the player tile
-- facing south. Move (607) leaves visibility alone; release (606) hides
-- the partner until its next step behind the release-ball latch. One
-- shared setup proves both entry points instead of paying the real
-- manager/controller boot twice.
function T.permitted_placement_lands_the_partner_on_the_player_tile()
  for _, method in ipairs({ "releaseNextToPlayer", "moveToPlayer" }) do
    local w = world("ALLOW")
    local partnerId = installFollower(w, 0)
    w.manager:show(partnerId)
    Assert.isTrue(w.controller[method](w.controller), method .. " acts on the permitted map")
    assertOnPlayerTile(w, partnerId, method)
    if method == "releaseNextToPlayer" then
      Assert.isFalse(w.manager:isVisible(partnerId), "the release hides the partner until its next step")
    else
      Assert.isTrue(w.manager:isVisible(partnerId), method .. " preserves a visible partner")
    end
    Assert.isTrue(w.controller:isMovementSettled(), method .. " leaves no stale trail behind")
    w.manager:dispose()
  end
end

-- The release latch clears on the first trail step after the release: the
-- pending release-ball transition starts, and a further ordinary step
-- reveals and trails the partner normally again.
function T.release_hides_until_the_next_trail_step_reveals()
  local w = world("ALLOW")
  local partnerId = installFollower(w, 0)
  w.manager:show(partnerId)
  Assert.isTrue(w.controller:releaseNextToPlayer())
  Assert.isFalse(w.manager:isVisible(partnerId), "the released partner is hidden")
  tickStationary(w, 6)
  Assert.isFalse(w.manager:isVisible(partnerId), "stationary ticks keep the release hidden")
  Assert.isTrue(w.player.current:tryStep("south"), "the fixture step must start")
  w.controller:update()
  drainPlayerStep(w)
  Assert.isTrue(w.manager:isVisible(partnerId), "the trail step after the release reveals the partner")
  Assert.isTrue(w.controller:isMovementSettled(), "the post-release trail settles")
  w.manager:dispose()
end

function T.release_cancels_an_in_flight_trail_without_touching_visibility()
  local w = world("ALLOW")
  local partnerId = installFollower(w, 0)
  w.manager:show(partnerId)
  Assert.isTrue(w.player.current:tryStep("south"), "the fixture step must start")
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the step starts a real follower trail")
  Assert.isTrue(w.controller:releaseNextToPlayer(), "the permitted release acts")
  Assert.isTrue(w.controller:isMovementSettled(), "the release drops the stale trail")
  assertOnPlayerTile(w, partnerId, "the release")
  Assert.isFalse(w.manager:isVisible(partnerId), "the release hides the partner until its next step")
  w.manager:dispose()
end

function T.hidden_release_keeps_the_partner_hidden_through_stationary_ticks()
  local w = world("ALLOW")
  local partnerId = installFollower(w, 0)
  w.manager:hide(partnerId)
  Assert.isTrue(w.controller:releaseNextToPlayer(), "the permitted release acts")
  assertOnPlayerTile(w, partnerId, "the release")
  Assert.isFalse(w.manager:isVisible(partnerId), "the release never shows a hidden partner")
  tickStationary(w, 8)
  Assert.isFalse(w.manager:isVisible(partnerId), "stationary ticks keep the partner hidden")
  assertOnPlayerTile(w, partnerId, "the stationary release")
  w.manager:dispose()
end

function T.without_a_follower_the_release_reports_false_and_touches_nothing()
  local w = world("ALLOW")
  Assert.isFalse(w.controller:releaseNextToPlayer(), "no follower means no release")
  Assert.isNil(w.manager:partnerId(), "the refusal installs nothing")
  w.manager:dispose()
end

function T.a_forbidden_map_refuses_without_moving_the_partner()
  local w = world("ALLOW")
  local partnerId = installFollower(w, 0)
  w.manager:show(partnerId)
  w.map.followMode = "PREVENT"
  local before = w.manager:getPosition(partnerId)
  Assert.isFalse(w.controller:releaseNextToPlayer(), "a forbidden map refuses the release")
  local after = w.manager:getPosition(partnerId)
  Assert.equal(after.fieldX, before.fieldX, "the refusal leaves the partner where it stands")
  Assert.equal(after.fieldZ, before.fieldZ, "the refusal leaves the partner where it stands")
  Assert.isTrue(w.manager:isVisible(partnerId), "the refusal leaves visibility alone")
  w.manager:dispose()
end

-- FollowMonIsNextToPlayer: a visible follower on a cardinally adjacent tile.
function T.next_to_player_needs_a_visible_cardinally_adjacent_partner()
  local w = world("ALLOW")
  Assert.isFalse(w.controller:isNextToPlayer(), "no follower is never next to the player")
  local partnerId = installFollower(w, 0)
  w.manager:show(partnerId)
  w.manager:setPosition(partnerId, { fieldX = PLAYER_TILE.fieldX, fieldZ = PLAYER_TILE.fieldZ, worldY = 0 })
  Assert.isFalse(w.controller:isNextToPlayer(), "on the player's own tile is not next to the player")
  w.manager:setPosition(partnerId, { fieldX = PLAYER_TILE.fieldX, fieldZ = PLAYER_TILE.fieldZ + 1, worldY = 0 })
  Assert.isTrue(w.controller:isNextToPlayer(), "one tile south is next to the player")
  w.manager:setPosition(partnerId, { fieldX = PLAYER_TILE.fieldX + 1, fieldZ = PLAYER_TILE.fieldZ + 1, worldY = 0 })
  Assert.isFalse(w.controller:isNextToPlayer(), "a diagonal tile is not next to the player")
  w.manager:setPosition(partnerId, { fieldX = PLAYER_TILE.fieldX - 1, fieldZ = PLAYER_TILE.fieldZ, worldY = 0 })
  w.manager:hide(partnerId)
  Assert.isFalse(w.controller:isNextToPlayer(), "a hidden partner is never next to the player")
  w.manager:dispose()
end

-- FollowMonRecall: the follower returns to the player's tile hidden.
function T.recall_puts_the_partner_hidden_on_the_player_tile()
  local w = world("ALLOW")
  Assert.isFalse(w.controller:recallToPlayer(), "no follower recalls nothing")
  local partnerId = installFollower(w, 0)
  w.manager:show(partnerId)
  w.manager:setPosition(partnerId, { fieldX = PLAYER_TILE.fieldX + 1, fieldZ = PLAYER_TILE.fieldZ, worldY = 0 })
  Assert.isTrue(w.controller:recallToPlayer(), "an active follower recalls")
  local position = w.manager:getPosition(partnerId)
  Assert.equal(position.fieldX, PLAYER_TILE.fieldX)
  Assert.equal(position.fieldZ, PLAYER_TILE.fieldZ)
  Assert.isFalse(w.manager:isVisible(partnerId), "the recalled partner is hidden")
  tickStationary(w, 8)
  Assert.isFalse(w.manager:isVisible(partnerId), "stationary ticks keep it hidden until the next step")
  w.manager:dispose()
end

function T.arrival_rejoin_hides_until_the_first_trail_step()
  local w = world("ALLOW")
  local partnerId = installFollower(w, 0)
  w.manager:show(partnerId)
  w.controller:rejoin("panel")
  assertOnPlayerTile(w, partnerId, "the arrival rejoin")
  Assert.isFalse(w.manager:isVisible(partnerId), "the arrival hides the rejoined partner")
  tickStationary(w, 6)
  Assert.isFalse(w.manager:isVisible(partnerId), "stationary ticks keep the arrival hidden")
  assertOnPlayerTile(w, partnerId, "the stationary arrival")
  Assert.isTrue(w.player.current:tryStep("south"), "the fixture step must start")
  w.controller:update()
  Assert.isTrue(w.manager:isVisible(partnerId), "the first observed trail step reveals the rejoined partner")
  drainPlayerStep(w)
  Assert.isTrue(w.manager:isVisible(partnerId), "the revealed partner stays visible")
  Assert.isTrue(w.controller:isMovementSettled(), "the arrival trail settles")
  Assert.equal(w.player.current.fieldZ, PLAYER_TILE.fieldZ + 1, "the player commits one tile south")
  local position = w.manager:getPosition(partnerId)
  Assert.equal(position.fieldZ, PLAYER_TILE.fieldZ, "the satisfied first step leaves the partner on the vacated tile")
  w.manager:dispose()
end

-- Retail's "visible flag" is the map object's invisible bit, so the command
-- answers true without a follower or while it is hidden, and false for a
-- shown follower (the one field-move scripts swap places with).
function T.inactive_or_visible_answers_no_follower_visible_and_hidden()
  local w = world("ALLOW")
  Assert.isTrue(w.controller:isInactiveOrVisible(), "no follower reads inactive")
  local partnerId = installFollower(w, 0)
  w.manager:show(partnerId)
  Assert.isFalse(w.controller:isInactiveOrVisible(), "a shown follower reads false")
  w.manager:hide(partnerId)
  Assert.isTrue(w.controller:isInactiveOrVisible(), "an active hidden follower reads true")
  w.manager:dispose()
end

function T.swap_exchanges_the_player_and_follower_tiles_and_faces_them_at_each_other()
  local w = world("ALLOW")
  local partnerId = installFollower(w, 0)
  w.manager:show(partnerId)
  w.manager:setPosition(
    partnerId,
    { fieldX = PLAYER_TILE.fieldX, fieldZ = PLAYER_TILE.fieldZ + 1 },
    { scripted = true }
  )
  w.controller:swapPositionsWithPlayer()
  local player = w.player.current
  Assert.equal(player.fieldX, PLAYER_TILE.fieldX)
  Assert.equal(player.fieldZ, PLAYER_TILE.fieldZ + 1, "the player takes the follower tile")
  Assert.equal(player.facing, "north", "the player turns back toward the vacated tile")
  local position = w.manager:getPosition(partnerId)
  Assert.equal(position.fieldZ, PLAYER_TILE.fieldZ, "the follower takes the player tile")
  Assert.equal(assert(w.manager:getById(partnerId)).facing, "south", "the follower keeps the player's old facing")
  Assert.isTrue(w.controller:isMovementSettled(), "the swap leaves no stale trail behind")
  tickStationary(w, 8)
  Assert.equal(w.manager:getPosition(partnerId).fieldZ, PLAYER_TILE.fieldZ, "the stationary ticks leave the swap alone")
  w.manager:dispose()
end

function T.swap_requires_an_adjacent_follower()
  local w = world("ALLOW")
  local partnerId = installFollower(w, 0)
  w.manager:setPosition(
    partnerId,
    { fieldX = PLAYER_TILE.fieldX + 3, fieldZ = PLAYER_TILE.fieldZ },
    { scripted = true }
  )
  Assert.throws(function()
    w.controller:swapPositionsWithPlayer()
  end)
  Assert.equal(w.player.current.fieldX, PLAYER_TILE.fieldX, "the refusal moves nothing")
  w.manager:dispose()
end

return { tests = T }
