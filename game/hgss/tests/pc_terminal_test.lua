local Assert = require("tests.support.Assert")
local PcTerminal = require("game.hgss.src.pc.PcTerminal")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")

local T = { tests = {} }

local function sourcePolicy()
  return {
    slots = {
      [0] = { role = "terminal.on", playMode = "forward" },
      [1] = { role = "terminal.off", playMode = "forward" },
    },
  }
end

function T.tests.terminal_effects_use_manifest_roles_and_release_once()
  local played, stopped = {}, {}
  local finished = false
  local prop = {
    play = function(_, role, mode)
      played[#played + 1] = { role = role, mode = mode }
    end,
    isFinished = function()
      return finished
    end,
    stop = function(_, role)
      stopped[#stopped + 1] = role
    end,
  }
  local terminal = PcTerminal.new({
    mailbox = {
      usedCount = function()
        return 2
      end,
    },
    hallOfFame = {
      isAvailable = function()
        return false
      end,
      total = function()
        return 0
      end,
    },
    photoAlbum = {
      usedCount = function()
        return 3
      end,
    },
    walkerAvailable = function()
      return false
    end,
    sourcePolicy = sourcePolicy(),
    resolveTerminalProp = function(propRef)
      Assert.equal(propRef, "pc_terminal", "the typed source prop reference is preserved")
      return prop
    end,
  })
  terminal:effect("start", "pc_terminal")
  terminal:effect("on", "pc_terminal")
  Assert.equal(played[1].role, "terminal.on", "slot zero uses its manifest role")
  Assert.equal(played[1].mode, "once", "terminal playback is one-shot")
  Assert.isFalse(terminal:effectFinished(), "the source wait remains pending before clip completion")
  finished = true
  Assert.isTrue(terminal:effectFinished(), "the exact active clip reports completion")
  terminal:effect("off", "pc_terminal")
  Assert.deepEqual(stopped, { "terminal.on" }, "a completed source clip releases before the next one starts")
  Assert.equal(played[2].role, "terminal.off", "slot one uses its manifest role")
  terminal:releaseEffect()
  terminal:releaseEffect()
  Assert.deepEqual(stopped, { "terminal.on", "terminal.off" }, "release stops the one active clip once")
end

function T.tests.counts_and_capsule_defer_read_canonical_owners_without_mutation()
  local terminal = PcTerminal.new({
    mailbox = {
      usedCount = function()
        return 4
      end,
    },
    hallOfFame = {
      isAvailable = function()
        return false
      end,
      total = function()
        return 0
      end,
    },
    photoAlbum = {
      usedCount = function()
        return 6
      end,
    },
    walkerAvailable = function()
      return false
    end,
    sourcePolicy = sourcePolicy(),
    resolveTerminalProp = function()
      error("counting does not resolve a prop")
    end,
  })
  Assert.equal(terminal:count("mailbox"), 4, "Mailbox count reads its owner")
  Assert.equal(terminal:count("photos"), 6, "Photo count reads its owner")
  Assert.equal(terminal:count("seals"), 0, "the alpha has no Seal Case inventory")
  Assert.equal(terminal:hallOfFameStatus(), 1, "missing saved HOF data follows the source warning branch")
  terminal:openCapsules()
end

local function seededPhoto(slot)
  return {
    schema = "g4-photo-v2",
    icon = 1,
    playerName = "GOLD",
    playerGender = 0,
    leadNickname = "LEAF",
    avatarState = "normal",
    mapSymbol = "MAP_PHOTO_TEST",
    fieldX = 1,
    fieldZ = 1,
    date = { year = 2010, month = 1, day = 2, weekday = 6 },
    hour = 11,
    minute = 24,
    party = {
      { species = "CHIKORITA", form = 0, gender = 0, shiny = false },
      false,
      false,
      false,
      false,
      false,
    },
    sourcePartyCount = 1,
    hiddenPropModels = { false, false },
  }
end

function T.tests.photo_album_full_answers_only_at_capacity()
  local album = PhotoAlbum.new()
  local updates = {}
  for slot = 0, 34 do
    updates[#updates + 1] = { slot = slot, value = seededPhoto(slot) }
  end
  assert(album:prepareChanges(0, updates)).publish()
  local terminal = PcTerminal.new({
    mailbox = {
      usedCount = function()
        return 0
      end,
    },
    hallOfFame = {
      isAvailable = function()
        return false
      end,
      total = function()
        return 0
      end,
    },
    photoAlbum = album,
    walkerAvailable = function()
      return false
    end,
    sourcePolicy = sourcePolicy(),
    resolveTerminalProp = function()
      error("the full query does not resolve a prop")
    end,
  })
  Assert.isFalse(terminal:photoAlbumFull(), "thirty-five seeded photos do not fill the album")
  assert(album:prepareChanges(album:revision(), { { slot = 35, value = seededPhoto(35) } })).publish()
  Assert.isTrue(terminal:photoAlbumFull(), "thirty-six seeded photos fill the album")
end

function T.tests.walker_count_reads_the_live_availability_callback()
  local available = true
  local terminal = PcTerminal.new({
    mailbox = {
      usedCount = function()
        return 0
      end,
    },
    hallOfFame = {
      isAvailable = function()
        return false
      end,
      total = function()
        return 0
      end,
    },
    photoAlbum = {
      usedCount = function()
        return 0
      end,
    },
    walkerAvailable = function()
      return available
    end,
    sourcePolicy = sourcePolicy(),
    resolveTerminalProp = function()
      error("counting does not resolve a prop")
    end,
  })
  Assert.equal(terminal:count("pokewalker"), 1, "an eligible live save offers the walker at the root")
  available = false
  Assert.equal(terminal:count("pokewalker"), 0, "an ineligible live save hides the walker count")
end

return T
