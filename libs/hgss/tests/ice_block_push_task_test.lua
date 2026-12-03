-- Ice block push task: the retail Task_PushIceBlock / IceBlock_UpdateSlide
-- state machine over its host seam, one source update per poll.

local Assert = require("tests.support.Assert")
local IceBlockPushTask = require("libs.hgss.src.script.tasks.IceBlockPushTask")

local T = {}

-- `checks` answers each successive next-tile check of the block.
local function rig(checks)
  local log = {}
  local checked = 0
  local host = {
    target = function()
      return { actorId = "block", direction = "east" }
    end,
    slideCheck = function(_, actorId, direction)
      Assert.deepEqual({ actorId, direction }, { "block", "east" })
      checked = checked + 1
      return assert(checks[checked], "unexpected slide check")
    end,
  }
  local actors = {
    beginScriptedAction = function(_, actorId, action)
      log[#log + 1] = "walk:" .. actorId .. ":" .. action.direction .. ":" .. action.speed
    end,
    advanceScriptedAction = function() end,
    commitScriptedAction = function(_, actorId)
      log[#log + 1] = "commit:" .. actorId
    end,
    setFacing = function(_, actorId, direction)
      log[#log + 1] = "face:" .. actorId .. ":" .. direction
    end,
  }
  local audio = {
    play = function(_, sound)
      log[#log + 1] = "play:" .. sound
    end,
    stop = function(_, sound)
      log[#log + 1] = "stop:" .. sound
    end,
  }
  return { services = { iceBlocks = host, actors = actors, audio = audio } }, log
end

local CLEAR = { occupied = false, wall = false, notIce = false }

-- Polls until the task completes, returning the polls it took.
local function run(ctx)
  local state = IceBlockPushTask.create({}, ctx)
  for poll = 1, 200 do
    if IceBlockPushTask.poll(state, ctx).complete then
      return poll
    end
  end
  error("the push never completed")
end

function T.the_block_slides_one_nine_update_tile_at_a_time_until_a_wall()
  local ctx, log = rig({ CLEAR, CLEAR, { occupied = false, wall = true, notIce = false } })
  local polls = run(ctx)
  Assert.deepEqual(log, {
    "play:SEQ_SE_GS_HYOUKAI_HIT",
    "play:SEQ_SE_GS_HYOUKAI_SUBERU",
    "walk:block:east:normal",
    "commit:block",
    "walk:block:east:normal",
    "commit:block",
    "stop:SEQ_SE_GS_HYOUKAI_SUBERU",
  })
  -- One update starts the slide sound, each tile takes a check and eight
  -- walked updates, then the final check and the two settling updates.
  Assert.equal(polls, 1 + 2 * 9 + 1 + 2)
end

function T.a_tile_off_the_ice_stops_the_block_unmerged()
  local ctx, log = rig({ { occupied = false, wall = false, notIce = true } })
  run(ctx)
  Assert.equal(log[#log], "stop:SEQ_SE_GS_HYOUKAI_SUBERU")
  for _, entry in ipairs(log) do
    Assert.isTrue(entry:sub(1, 5) ~= "face:", "a stopped block keeps facing south")
  end
end

-- An occupant merges the block even on a wall or off the ice; only an ice
-- block occupant turns north with it.
function T.an_occupant_merges_the_block_and_only_another_block_turns_with_it()
  local ctx, log = rig({ { occupied = true, occupantBlock = "other", wall = true, notIce = true } })
  run(ctx)
  Assert.deepEqual(log, {
    "play:SEQ_SE_GS_HYOUKAI_HIT",
    "play:SEQ_SE_GS_HYOUKAI_SUBERU",
    "play:SEQ_SE_GS_HYOUKAI_KETUGOU",
    "face:other:north",
    "face:block:north",
    "stop:SEQ_SE_GS_HYOUKAI_SUBERU",
  })

  local npcCtx, npcLog = rig({ { occupied = true, wall = false, notIce = false } })
  run(npcCtx)
  Assert.equal(npcLog[4], "face:block:north", "a block meeting any other object merges alone")
  Assert.equal(npcLog[5], "stop:SEQ_SE_GS_HYOUKAI_SUBERU")
end

return { tests = T }
