-- The windowless import run: which ROMs it imports, and the stdout lines and
-- exit status RecompLauncher acts on.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local RomPrepare = require("app.src.launcher.RomPrepare")

local T = {}

-- One importer whose queued work ends in `outcome` after two updates.
local function scriptedImporter(outcome, queued)
  local updates = 0
  local importer = {}
  function importer:queuePath(path)
    queued[#queued + 1] = path
  end
  function importer:update()
    updates = updates + 1
  end
  function importer:status()
    if updates < 2 then
      return { state = "verifying", progress = updates / 2, stageLabel = "Verifying ROM" }
    end
    if outcome == true then
      return { state = "complete", progress = 1 }
    end
    return { state = "error", progress = 0.5, error = outcome, errorCode = outcome.code }
  end
  return importer
end

---@param roms table<string, string>
---@param installed table<string, boolean>
---@param outcomes table<string, true|Errors.Error>
local function run(roms, installed, outcomes)
  local lines, queued = {}, {}
  local status = RomPrepare.run(roms, {
    installed = function(versionId)
      return installed[versionId] == true
    end,
    newImporter = function(versionId)
      return scriptedImporter(assert(outcomes[versionId], "unexpected import of " .. versionId), queued)
    end,
    sleep = function() end,
    write = function(line)
      lines[#lines + 1] = line
    end,
  })
  return status, lines, queued
end

function T.imports_each_named_rom_and_reports_progress_over_all_of_them()
  local status, lines, queued = run(
    { heartgold = "h.nds", soulsilver = "s.zip" },
    {},
    { heartgold = true, soulsilver = true }
  )
  Assert.equal(status, 0)
  Assert.deepEqual(queued, { "h.nds", "s.zip" })
  Assert.deepEqual(lines, {
    "progress 0.00 Pokemon HeartGold: Verifying ROM",
    "progress 0.25 Pokemon HeartGold: Verifying ROM",
    "progress 0.50 Pokemon SoulSilver: Verifying ROM",
    "progress 0.75 Pokemon SoulSilver: Verifying ROM",
    "progress 1 Ready to play",
  })
end

function T.an_installed_game_is_never_imported_again()
  local installed = { heartgold = true }
  local status, lines, queued = run({ heartgold = "h.nds" }, installed, {})
  Assert.equal(status, 0)
  Assert.deepEqual(lines, { "progress 1 Already set up" })
  Assert.equal(#queued, 0)

  status, lines = run({}, installed, {})
  Assert.equal(status, 0, "a run after an update needs no ROM")
  Assert.deepEqual(lines, { "progress 1 Already set up" })
end

function T.a_run_with_nothing_to_import_and_no_game_fails()
  local status = run({}, {}, {})
  Assert.equal(status, 1)
end

function T.a_rom_only_the_player_can_replace_names_its_input()
  for code, expected in pairs({
    ROM_VERSION_MISMATCH = "wrong-input soulsilver This is the other game. Choose your US copy of Pokemon SoulSilver.",
    NDS_UNKNOWN_ROM = "wrong-input soulsilver This copy isn't supported. Choose an unmodified US copy of Pokemon SoulSilver.",
    NDS_TOO_SMALL = "wrong-input soulsilver This copy isn't supported. Choose an unmodified US copy of Pokemon SoulSilver.",
    ZIP_READ_FAILED = "wrong-input soulsilver The zip couldn't be read. Choose the .nds file itself, or zip it again.",
  }) do
    local status, lines = run({ soulsilver = "x.nds" }, {}, { soulsilver = Errors.new(code, "rejected") })
    Assert.equal(status, 1)
    Assert.equal(lines[#lines], expected)
  end
end

function T.any_other_failure_does_not_blame_the_rom()
  local status, lines = run(
    { soulsilver = "x.nds" },
    {},
    { soulsilver = Errors.new("ROM_ARCHIVE_WRITE_FAILED", "disk is full") }
  )
  Assert.equal(status, 1)
  Assert.isNil(lines[#lines]:find("wrong-input", 1, true))
  Assert.notNil(lines[#lines]:find("disk is full", 1, true))
end

return { tests = T }
