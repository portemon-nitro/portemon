-- Central friendship arithmetic: the retail MonApplyFriendshipMod band table
-- (tmp/pokeheartgold src/pokemon.c) with its Luxury Ball, same-map-section,
-- and Soothe Bell bonuses, plus the event mood companions
-- (src/pokemon_mood.c). All ten events across all three friendship tiers
-- resolve to their source deltas; bonuses apply only to positive deltas
-- before the 150-percent held-item scaling with integer division; results
-- clamp to 0..255; eggs never move.

local Assert = require("tests.support.Assert")

local Friendship = require("libs.mons.src.gen4.Friendship")

local T = {}

local function facts(overrides)
  local base = { friendship = 70, ball = "POKE_BALL", eggLocation = 0, heldBoost = false, isEgg = false }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      base[key] = value
    end
  end
  return base
end

function T.band_table_matches_the_retail_events()
  local cases = {
    { event = "GROW_LEVEL", lo = 5, med = 3, hi = 2 },
    { event = "VITAMIN", lo = 5, med = 3, hi = 2 },
    { event = "BATTLE_ITEM", lo = 1, med = 1, hi = 0 },
    { event = "LEAGUE_BATTLE", lo = 3, med = 2, hi = 1 },
    { event = "LEARN_TMHM", lo = 1, med = 1, hi = 0 },
    { event = "WALKING", lo = 1, med = 1, hi = 1 },
    { event = "FAINT_SMALL", lo = -1, med = -1, hi = -1 },
    { event = "HEAL_FIELD_PSN", lo = -5, med = -5, hi = -10 },
    { event = "FAINT_LARGE", lo = -5, med = -5, hi = -10 },
    { event = "CONTEST_WIN", lo = 3, med = 2, hi = 1 },
  }
  for _, case in ipairs(cases) do
    local id = assert(Friendship.EVENT[case.event], "the event names its retail kind")
    Assert.equal(Friendship.bandFor(id, 0), case.lo, case.event .. " low tier")
    Assert.equal(Friendship.bandFor(id, 99), case.lo, case.event .. " stays low below one hundred")
    Assert.equal(Friendship.bandFor(id, 100), case.med, case.event .. " mid tier starts at one hundred")
    Assert.equal(Friendship.bandFor(id, 199), case.med, case.event .. " stays mid below two hundred")
    Assert.equal(Friendship.bandFor(id, 200), case.hi, case.event .. " high tier starts at two hundred")
    Assert.equal(Friendship.bandFor(id, 255), case.hi, case.event .. " stays high at the top")
  end
end

function T.event_application_clamps_without_bonuses()
  Assert.equal(Friendship.applyEvent(facts({ friendship = 70 }), Friendship.EVENT.GROW_LEVEL, 7), 75)
  Assert.equal(Friendship.applyEvent(facts({ friendship = 253 }), Friendship.EVENT.GROW_LEVEL, 7), 255)
  Assert.equal(
    Friendship.applyEvent(facts({ friendship = 0 }), Friendship.EVENT.FAINT_SMALL, 7),
    0,
    "negative deltas floor at zero"
  )
end

function T.event_bonuses_apply_before_the_percent_step()
  Assert.equal(
    Friendship.applyEvent(facts({ friendship = 70, ball = "LUXURY_BALL" }), Friendship.EVENT.GROW_LEVEL, 7),
    76,
    "the luxury ball contributes one extra point"
  )
  Assert.equal(
    Friendship.applyEvent(facts({ friendship = 70, eggLocation = 7 }), Friendship.EVENT.GROW_LEVEL, 7),
    76,
    "a matching map section contributes one extra point"
  )
  Assert.equal(
    Friendship.applyEvent(facts({ friendship = 70, heldBoost = true }), Friendship.EVENT.GROW_LEVEL, 7),
    77,
    "five scaled by 150 percent truncates to seven"
  )
  Assert.equal(
    Friendship.applyEvent(
      facts({ friendship = 70, ball = "LUXURY_BALL", eggLocation = 7, heldBoost = true }),
      Friendship.EVENT.GROW_LEVEL,
      7
    ),
    80,
    "increments precede the percent step: seven scales to ten"
  )
end

function T.event_bonuses_skip_non_positive_deltas()
  Assert.equal(
    Friendship.applyEvent(
      facts({ friendship = 70, ball = "LUXURY_BALL", eggLocation = 7, heldBoost = true }),
      Friendship.EVENT.FAINT_SMALL,
      7
    ),
    69,
    "negative deltas take no bonus"
  )
end

function T.event_application_skips_eggs()
  Assert.equal(
    Friendship.applyEvent(facts({ friendship = 70, isEgg = true }), Friendship.EVENT.GROW_LEVEL, 7),
    70,
    "eggs never gain friendship"
  )
end

function T.item_application_ignores_eggs_like_the_source_write()
  Assert.equal(
    Friendship.applyItem(facts({ friendship = 70, isEgg = true }), 5, 7),
    75,
    "the source item write never checks for eggs"
  )
end

function T.item_application_matches_the_party_item_write()
  Assert.equal(Friendship.applyItem(facts({ friendship = 70 }), 5, 7), 75)
  Assert.equal(Friendship.applyItem(facts({ friendship = 255 }), 5, 7), 255, "a full mon takes no positive delta")
  Assert.equal(Friendship.applyItem(facts({ friendship = 0 }), -10, 7), 0, "an empty mon takes no negative delta")
  Assert.equal(
    Friendship.applyItem(
      facts({ friendship = 70, ball = "LUXURY_BALL", eggLocation = 7, heldBoost = true }),
      5,
      7
    ),
    80,
    "item bonuses share the event order"
  )
  Assert.equal(
    Friendship.applyItem(
      facts({ friendship = 70, ball = "LUXURY_BALL", eggLocation = 7, heldBoost = true }),
      -5,
      7
    ),
    65,
    "item penalties take no bonus"
  )
end

function T.walking_skip_reads_the_low_draw_bit()
  local draws = { 1, 0 }
  local rng = {
    nextU16 = function()
      return table.remove(draws, 1)
    end,
  }
  Assert.isTrue(Friendship.walkingSkipped(rng), "an odd draw skips the walking tick")
  Assert.isFalse(Friendship.walkingSkipped(rng), "an even draw applies the walking tick")
end

function T.event_moods_match_the_retail_companions()
  Assert.equal(Friendship.MOOD_BY_EVENT[Friendship.EVENT.GROW_LEVEL], 40)
  Assert.equal(Friendship.MOOD_BY_EVENT[Friendship.EVENT.LEAGUE_BATTLE], 50)
  Assert.equal(Friendship.MOOD_BY_EVENT[Friendship.EVENT.LEARN_TMHM], 40)
  Assert.equal(Friendship.MOOD_BY_EVENT[Friendship.EVENT.HEAL_FIELD_PSN], -50)
  Assert.equal(Friendship.MOOD_BY_EVENT[Friendship.EVENT.FAINT_SMALL], -80)
  Assert.equal(Friendship.MOOD_BY_EVENT[Friendship.EVENT.FAINT_LARGE], -100)
end

function T.mood_application_clamps_to_the_signed_byte()
  Assert.equal(Friendship.applyMood(100, 40), 127)
  Assert.equal(Friendship.applyMood(-100, -50), -127)
  Assert.equal(Friendship.applyMood(10, 5), 15)
end

function T.faint_events_follow_the_thirty_level_gap()
  Assert.equal(Friendship.faintEvent(9, 9), Friendship.EVENT.FAINT_SMALL, "an even knockout takes the small penalty")
  Assert.equal(Friendship.faintEvent(9, 38), Friendship.EVENT.FAINT_SMALL, "a 29-level gap takes the small penalty")
  Assert.equal(Friendship.faintEvent(9, 39), Friendship.EVENT.FAINT_LARGE, "a 30-level gap takes the large penalty")
  Assert.equal(Friendship.faintEvent(50, 9), Friendship.EVENT.FAINT_SMALL, "a stronger knockout takes the small penalty")
end

function T.item_tier_bands_follow_the_friendship_tiers()
  local bands = { lo = 5, med = 3, hi = 2 }
  Assert.equal(Friendship.tierBand(bands, 0), 5)
  Assert.equal(Friendship.tierBand(bands, 99), 5)
  Assert.equal(Friendship.tierBand(bands, 100), 3)
  Assert.equal(Friendship.tierBand(bands, 199), 3)
  Assert.equal(Friendship.tierBand(bands, 200), 2)
  Assert.equal(Friendship.tierBand(bands, 255), 2)
end

return { tests = T }
