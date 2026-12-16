-- Ladder transitions own two source presentation facts beyond the ordinary
-- profile motion: the arrival is placed north of the floor offset before the
-- vertical return, and the profile's motion completes before the destination
-- step-off begins.

local Assert = require("tests.support.Assert")
local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
local FieldTransitionProfile = require("libs.hgss.src.transition.FieldTransitionProfile")

local T = {}

local function ladderFixture(profile, facing, worldY)
  local events = {}
  local player = {
    motion = "idle",
    facing = facing,
    motionTicks = 0,
    motionDuration = 2,
    updateFixed = function(self)
      if self.motion ~= "transition" and self.motion ~= "walking" then
        return false
      end
      self.motionTicks = self.motionTicks + 1
      if self.motionTicks >= self.motionDuration then
        self.motion = "idle"
        self.motionTicks = 0
      end
      return true
    end,
    beginTransitionLadderExit = function(self, ladderFacing)
      events[#events + 1] = { "ladder_exit", ladderFacing }
      self.motion = "transition"
      self.motionTicks = 0
      self.motionDuration = 2
      return true
    end,
    beginTransitionLadderDownExit = function(self, ladderFacing)
      events[#events + 1] = { "ladder_down_exit", ladderFacing }
      self.motion = "transition"
      self.motionTicks = 0
      self.motionDuration = 2
      return true
    end,
    beginTransitionVerticalReturn = function(self, anchorY)
      events[#events + 1] = { "vertical_return", anchorY }
      self.motion = "transition"
      self.motionTicks = 0
      self.motionDuration = 2
      return true
    end,
    beginTransitionStep = function(self, direction)
      events[#events + 1] = { "step", direction }
      self.motion = "walking"
      self.motionTicks = 0
      self.motionDuration = 2
      return true
    end,
  }
  local transition
  local prepared = {}
  transition = FieldTransition.new({
    loader = {
      requestWarp = function()
        return true
      end,
    },
    player = player,
    resolveDestination = function()
      return {
        destinationMap = { mapId = 60 },
        destinationWarp = { x = 6, z = 16 },
        fieldX = 6,
        fieldZ = 16,
        surfaceId = 0,
        worldY = worldY,
      }
    end,
    prepare = function(resolution, destinationFacing)
      prepared.resolutionWorldY = resolution.worldY
      prepared.facing = destinationFacing
      prepared.anchorY = transition.destinationAnchorY
      events[#events + 1] = { "prepare", destinationFacing, resolution.worldY }
      return { facing = destinationFacing }
    end,
    commit = function()
      events[#events + 1] = { "commit" }
    end,
    onProfile = function(profileId, phase)
      events[#events + 1] = { "profile:" .. phase, profileId, transition.destinationFacing }
    end,
    onProfileMotionComplete = function(profileId, phase, family)
      events[#events + 1] = { "motion_complete", profileId, phase, family }
    end,
    playSound = function() end,
    stopSound = function() end,
  })
  return transition, player, prepared, events
end

local function drive(transition, limit)
  local ticks = 0
  while transition.phase ~= "idle" and transition.phase ~= "error" and ticks < limit do
    ticks = ticks + 1
    transition:updateFixed()
    transition:updateSourceFrame()
  end
  Assert.equal(transition.phase, "idle", "the ladder transition completes")
  return ticks
end

local function eventIndex(events, name, direction)
  for index, event in ipairs(events) do
    if event[1] == name and (direction == nil or event[2] == direction) then
      return index, event
    end
  end
  return nil, nil
end

local function motionCompleteIndex(events, phase)
  for index, event in ipairs(events) do
    if event[1] == "motion_complete" and event[3] == phase then
      return index, event
    end
  end
  return nil, nil
end

local function verticalEventAnchor(events, index)
  return assert(events[index])[2]
end

function T.ladder_destination_places_the_arriver_north_below_or_above_the_floor()
  for _, case in ipairs({
    { profile = FieldTransitionProfile.LADDER, offset = -2, step = "north" },
    { profile = FieldTransitionProfile.LADDER_DOWN, offset = 2, step = "south" },
  }) do
    local transition, _, prepared, events = ladderFixture(case.profile, "south", 10)
    transition:start({ mapId = 61 }, {
      warp = { index = 0, x = 6, z = 15, destinationMapId = 60, destinationWarpId = 0 },
      transition = FieldTransitionProfile.fixed(case.profile),
    }, "south")

    drive(transition, 400)
    Assert.equal(prepared.anchorY, 10, "the anchor keeps the pre-offset floor height")
    Assert.equal(
      prepared.resolutionWorldY,
      10 + case.offset,
      "profile " .. case.profile .. " places the arrival two tiles off the floor"
    )
    Assert.equal(prepared.facing, "north", "the arrival placement faces north before the vertical return")
    local enterIndex, enterEvent = eventIndex(events, "profile:enter")
    Assert.notNil(enterEvent, "the destination enter routine dispatches")
    Assert.equal(enterEvent[3], "north", "the destination placement sees the north arrival facing")
    local verticalIndex = eventIndex(events, "vertical_return")
    local completeIndex, completeEvent = motionCompleteIndex(events, "enter")
    local stepIndex, stepEvent = eventIndex(events, "step")
    Assert.equal(verticalEventAnchor(events, verticalIndex), 10, "the vertical return targets the floor anchor")
    Assert.notNil(completeEvent, "the profile motion completion hook fires")
    Assert.equal(completeEvent[2], case.profile, "the completion hook carries the profile")
    Assert.equal(completeEvent[3], "enter", "the completion hook names the destination phase")
    Assert.equal(
      completeEvent[4],
      FieldTransitionProfile.ROUTINE_FAMILIES[case.profile].enter,
      "the completion hook carries the enter routine family"
    )
    Assert.notNil(stepEvent, "the destination step-off runs after the return")
    Assert.equal(stepEvent[2], case.step, "the step-off direction follows the ladder profile")
    Assert.isTrue(verticalIndex < completeIndex, "the vertical return finishes before walking is restored")
    Assert.isTrue(completeIndex < stepIndex, "walking is restored before the step-off begins")
  end
end

return { tests = T }
