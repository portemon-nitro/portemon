-- TrainerCardController contract tests: the close-input-only card controller
-- receives the authoritative player profile and audited card facts
-- (gender, play time, score, Pokedex flag/count, star count, adventure start)
-- and copies the immutable fields at construction, so later mutation of the
-- caller's record cannot change the open card. Status exposes exactly the
-- implemented front-card facts plus the open flag, fresh per call. Play time
-- stays live through the injected PlayTime owner and the source colon phase
-- advances once per fixed tick. It owns no Start Menu internals: a cancel
-- edge records exactly one { kind = "close" } result; every foreign input
-- changes nothing; dispose is idempotent and discards a pending result.

local Assert = require("tests.support.Assert")
local PlayTime = require("libs.hgss.src.save.PlayTime")
local TrainerCardController = require("libs.hgss.src.ui.TrainerCardController")

local T = {
  tests = {},
}

local function throws(fn)
  return Assert.throws(fn)
end

local function demoProfile()
  return { name = "GOLD", gender = 0, trainerId = 0, money = 3000 }
end

local function makeOptions(overrides)
  local options = {
    profile = demoProfile(),
    playTime = PlayTime.new(0),
    score = 42,
    pokedexObtained = true,
    pokedexCount = 123,
    stars = 2,
    adventureStartedAt = { year = 2026, month = 12, day = 16 },
  }
  for key, value in pairs(overrides or {}) do
    options[key] = value
  end
  return options
end

local function fixture(overrides)
  return TrainerCardController.new(makeOptions(overrides))
end

function T.tests.construction_requires_the_profile_and_card_facts()
  throws(function()
    TrainerCardController.new({})
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ profile = {} }))
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ profile = { name = "GOLD", trainerId = 0, money = 3000 } }))
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ profile = { name = "GOLD", gender = 0, trainerId = 0 } }))
  end)
  local missingPlayTime = makeOptions()
  missingPlayTime.playTime = nil
  throws(function()
    TrainerCardController.new(missingPlayTime)
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ playTime = { seconds = "bad" } }))
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ score = -1 }))
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ pokedexObtained = "yes" }))
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ pokedexCount = -1 }))
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ stars = 6 }))
  end)
  throws(function()
    TrainerCardController.new(makeOptions({ adventureStartedAt = { year = 2026, month = 13, day = 1 } }))
  end)
  Assert.notNil(fixture())
end

function T.tests.status_exposes_exactly_the_implemented_profile_fields()
  local status = fixture():status()
  Assert.equal(status.open, true)
  Assert.equal(status.name, "GOLD")
  Assert.equal(status.trainerId, 0)
  Assert.equal(status.gender, 0)
  Assert.keySet(
    status,
    "adventureStartedAt,gender,money,name,open,playTimeColonVisible,playTimeSeconds,pokedexCount,pokedexObtained,score,stars,trainerId,visibleTrainerId"
  )
end

function T.tests.status_passes_boundary_profile_values_through()
  local controller = TrainerCardController.new({
    profile = { name = "ABCDEFG", gender = 1, trainerId = 0x1234FFFF, money = 999999 },
    playTime = PlayTime.new(3599999),
    score = 99999999,
    pokedexObtained = true,
    pokedexCount = 493,
    stars = 5,
    adventureStartedAt = { year = 2026, month = 12, day = 16 },
  })
  local status = controller:status()
  Assert.equal(status.name, "ABCDEFG")
  Assert.equal(status.trainerId, 0x1234FFFF)
  Assert.equal(status.visibleTrainerId, 65535)
  Assert.equal(status.gender, 1)
  Assert.equal(status.money, 999999)
  Assert.equal(status.playTimeSeconds, 3599999)
  Assert.equal(status.score, 99999999)
  Assert.equal(status.pokedexObtained, true)
  Assert.equal(status.pokedexCount, 493)
  Assert.equal(status.stars, 5)
  Assert.deepEqual(status.adventureStartedAt, { year = 2026, month = 12, day = 16 })
end

function T.tests.adventure_start_date_may_be_unknown_and_is_copied()
  local unknown = fixture({ adventureStartedAt = false }):status()
  Assert.equal(unknown.adventureStartedAt, false, "an unknown adventure start stays false")

  local options = makeOptions()
  local controller = TrainerCardController.new(options)
  options.adventureStartedAt.year = 1999
  local status = controller:status()
  Assert.equal(status.adventureStartedAt.year, 2026, "the card keeps the construction-time date copy")
  status.adventureStartedAt.year = 1998
  Assert.equal(controller:status().adventureStartedAt.year, 2026, "caller mutation of status cannot change the card")
end

function T.tests.live_play_time_reads_the_owner_and_colon_blinks_on_fixed_ticks()
  local playTime = PlayTime.new(0)
  playTime:start()
  local controller = fixture({ playTime = playTime })
  Assert.equal(controller:status().playTimeSeconds, 0)
  Assert.equal(controller:status().playTimeColonVisible, true, "the opening frame shows the colon")
  playTime:advance(125)
  Assert.equal(controller:status().playTimeSeconds, 125, "status samples the live play-time owner")
  Assert.equal(controller:status().playTimeColonVisible, true, "the colon is unchanged before the first tick")
  for _ = 1, 15 do
    controller:updateFixed({})
  end
  Assert.equal(controller:status().playTimeColonVisible, true, "the first 15 fixed ticks keep the colon visible")
  controller:updateFixed({})
  Assert.equal(controller:status().playTimeColonVisible, false, "the 16th tick enters the hidden half-cycle")
  for _ = 1, 14 do
    controller:updateFixed({})
  end
  Assert.equal(controller:status().playTimeColonVisible, false, "the hidden half-cycle lasts 15 ticks")
  controller:updateFixed({})
  Assert.equal(controller:status().playTimeColonVisible, true, "the colon returns on the next cycle")
end

function T.tests.open_and_cancel_emit_card_effects()
  local effects = {}
  local controller = fixture({
    playTime = PlayTime.new(62),
    effect = function(sequence)
      effects[#effects + 1] = sequence
    end,
  })
  Assert.deepEqual(effects, { "SEQ_SE_DP_CARD3" })
  controller:updateFixed({ { type = "cancel" } })
  Assert.equal(effects[2], "SEQ_SE_GS_GEARCANCEL")
end

function T.tests.construction_copies_the_required_fields()
  local profile = { name = "GOLD", gender = 0, trainerId = 0, money = 3000 }
  local controller = TrainerCardController.new(makeOptions({ profile = profile }))
  profile.name = "HIKARI"
  profile.trainerId = 1
  profile.gender = 1
  profile.money = 1
  local status = controller:status()
  Assert.equal(status.name, "GOLD", "the card keeps the construction-time profile copy")
  Assert.equal(status.trainerId, 0)
  Assert.equal(status.gender, 0)
  Assert.equal(status.money, 3000)
end

function T.tests.a_dismiss_edge_records_one_close_result()
  local controller = fixture()
  Assert.isTrue(controller:status().open, "the card starts open")
  controller:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(controller:takeResult(), { kind = "close" }, "dismiss closes exactly like cancel")
  Assert.equal(controller:takeResult(), nil, "the close result is delivered exactly once")
  Assert.isFalse(controller:status().open, "the card is closed")
end

function T.tests.dismiss_ends_the_batch_so_later_input_cannot_reopen_the_card()
  local controller = fixture()
  controller:updateFixed({ { type = "dismiss" }, { type = "confirm" } })
  Assert.deepEqual(controller:takeResult(), { kind = "close" }, "only the terminal close survives the batch")
end

function T.tests.a_cancel_edge_records_one_close_result()
  local controller = fixture()
  controller:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(controller:takeResult(), { kind = "close" })
  Assert.equal(controller:takeResult(), nil, "the close result is delivered exactly once")
end

function T.tests.foreign_input_changes_nothing()
  local controller = fixture()
  controller:updateFixed({
    { type = "navigate", direction = "south" },
    { type = "confirm" },
    { type = "menu" },
    { type = "pointer_down", pointerId = "touch:1", x = 192, y = 19 },
    { type = "pointer_up", pointerId = "touch:1", x = 192, y = 19 },
  })
  Assert.equal(controller:takeResult(), nil, "foreign input must never close or launch the card")
  local status = controller:status()
  Assert.equal(status.open, true, "the card stays open under foreign input")
  Assert.equal(status.trainerId, 0, "the presentation is unchanged")
end

function T.tests.the_menu_edge_does_not_close_the_card()
  local controller = fixture()
  controller:updateFixed({ { type = "menu" } })
  Assert.equal(controller:takeResult(), nil, "the menu key must not tear down a child application")
  Assert.equal(controller:status().open, true)
end

function T.tests.dispose_is_idempotent_and_discards_a_pending_result()
  local controller = fixture()
  controller:updateFixed({ { type = "cancel" } })
  controller:dispose()
  controller:dispose()
  Assert.equal(controller:takeResult(), nil, "dispose discards the pending close result")
  Assert.equal(controller:status().open, false)
end

function T.tests.update_fixed_after_close_is_a_noop()
  local controller = fixture()
  controller:updateFixed({ { type = "cancel" } })
  controller:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(controller:takeResult(), { kind = "close" }, "only the first cancel edge produces the close result")
  Assert.equal(controller:takeResult(), nil, "the second cancel edge produces nothing")
end

return T
