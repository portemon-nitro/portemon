-- The windowless import run: which ROMs it imports, and the stdout lines and
-- exit status RecompLauncher acts on.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local RomPrepare = require("app.src.launcher.RomPrepare")
local GameVersion = require("romdump.src.source.GameVersion")
local RomArchive = require("romdump.src.source.RomArchive")
local RomSource = require("romdump.src.source.RomSource")
local ZipBuilder = require("tests.support.ZipBuilder")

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
---@param stored table<string, RomPrepareStoredCopy>
---@param outcomes table<string, true|Errors.Error>
local function run(roms, stored, outcomes)
  local lines, queued = {}, {}
  local status = RomPrepare.run(roms, {
    storedCopy = function(versionId)
      return stored[versionId]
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
  local stored = { heartgold = "ready" }
  local status, lines, queued = run({ heartgold = "h.nds" }, stored, {})
  Assert.equal(status, 0)
  Assert.deepEqual(lines, { "progress 1 Already set up" })
  Assert.equal(#queued, 0)

  status, lines = run({}, stored, {})
  Assert.equal(status, 0, "a run after an update needs no ROM")
  Assert.deepEqual(lines, { "progress 1 Already set up" })
end

function T.one_stored_game_never_answers_for_the_other()
  local status, _, queued = run({ soulsilver = "s.nds" }, { heartgold = "ready" }, { soulsilver = true })
  Assert.equal(status, 0)
  Assert.deepEqual(queued, { "s.nds" })

  status = run({ soulsilver = "s.nds" }, { heartgold = "damaged", soulsilver = "ready" }, {})
  Assert.equal(status, 0, "only the named game matters")
end

function T.a_damaged_stored_copy_is_imported_again_or_fails_the_run()
  local status, lines, queued = run({ heartgold = "h.nds" }, { heartgold = "damaged" }, { heartgold = true })
  Assert.equal(status, 0)
  Assert.deepEqual(queued, { "h.nds" })
  Assert.equal(lines[#lines], "progress 1 Ready to play")

  status, lines = run({}, { heartgold = "ready", soulsilver = "damaged" }, {})
  Assert.equal(status, 1)
  Assert.deepEqual(lines, { "The stored copy of Pokemon SoulSilver is damaged." })
end

function T.a_stored_copy_is_ready_only_with_the_exact_rom_inside()
  local rom = "SYNTHETIC-ROM"
  local romSha1 = RomSource.fromString(rom):sha1()
  local path = RomArchive.path(romSha1)
  local realInfo = GameVersion.info
  GameVersion.info = function()
    return { sha1 = romSha1 }
  end
  local ok, err = pcall(function()
    Assert.isTrue(love.filesystem.createDirectory("roms"))
    Assert.isNil(RomPrepare.storedCopy("heartgold"))
    for _, case in ipairs({
      { bytes = ZipBuilder.build({ { name = "game.nds", data = rom } }), state = "ready" },
      { bytes = ZipBuilder.build({ { name = "game.nds", data = "ANOTHER-ROM" } }), state = "damaged" },
      { bytes = "not a zip", state = "damaged" },
    }) do
      Assert.isTrue(love.filesystem.write(path, case.bytes))
      Assert.equal(RomPrepare.storedCopy("heartgold"), case.state)
    end
  end)
  GameVersion.info = realInfo
  love.filesystem.remove(path)
  if not ok then
    error(err, 0)
  end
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
