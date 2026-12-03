local Assert = require("tests.support.Assert")
local FieldMoveCuePresenter = require("game.hgss.src.field.FieldMoveCuePresenter")

local T = {}

function T.cutins_keep_their_active_request_identity()
  local started, checked = {}, {}
  local cue = {
    startCutIn = function(_, slot, variant)
      started[#started + 1] = { slot = slot, variant = variant }
      return #started
    end,
    isBlockingCueFinished = function(_, id)
      checked[#checked + 1] = id
      return true
    end,
    cancelBlockingCue = function() end,
    takeFlyFadeLease = function() return nil end,
    cancelCompletedFlyFade = function() return true end,
  }
  local presenter = FieldMoveCuePresenter.new({ scripts = { fieldMoveCue = cue } })

  presenter:startCutIn({ slot = 0, variant = "fly" })
  Assert.isTrue(presenter:cutInDone())
  Assert.isNil(presenter:takeFlyFadeLease(), "the completed ordinary Fly owns no synthetic fade in this double")

  presenter:startCutIn({ slot = 0, variant = "fly_with_follower" })
  Assert.isTrue(presenter:cutInDone())
  Assert.isNil(presenter:takeFlyFadeLease(), "the completed follower Fly also clears its handoff slot")
  Assert.deepEqual(checked, { 1, 2 }, "the presenter polls each cut-in's own blocking request")
  Assert.deepEqual(started, {
    { slot = 0, variant = "fly" },
    { slot = 0, variant = "fly_with_follower" },
  })
end

return { tests = T }
