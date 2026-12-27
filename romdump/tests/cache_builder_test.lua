-- Real-composition contract for CacheBuilder over the embedded runtime:
-- a targeted prepare in a private save root with no registered source
-- fails with its causal error while still flushing a durable snapshot,
-- and a warm repeat prepare keeps the same generation identity while
-- committing nothing. The builder auto-binds a registered source, so
-- the source-less premise only holds against an isolated root: every
-- run below is a real CLI child process rooted in a fresh private XDG
-- data home, never the runner-prepared shared root this suite may run
-- under. Source-backed prepares are proven by the ROM lifecycle and
-- native producer suites.

local Assert = require("tests.support.Assert")

local T = {}

local LOVE_RUNNER = "scripts/lib/love.sh"

local function shellQuote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function run(command)
  local handle = assert(io.popen(command .. ' 2>&1; echo "__exit=$?"', "r"), "could not start: " .. command)
  local output = handle:read("*a") or ""
  handle:close()
  local exit = output:match("__exit=(%d+)%s*$")
  Assert.notNil(exit, "the command reported no exit status: " .. command .. "\n" .. output)
  return (output:gsub("__exit=%d+%s*$", "")), tonumber(assert(exit))
end

local function privateRoot()
  local handle = assert(io.popen("mktemp -d", "r"), "mktemp -d could not start")
  local path = (handle:read("*l") or ""):gsub("^%s+", ""):gsub("%s+$", "")
  handle:close()
  Assert.isTrue(path ~= "", "mktemp -d produced no path")
  return path
end

local function prepareBootstrap(dataHome)
  local command = "env XDG_DATA_HOME="
    .. shellQuote(dataHome)
    .. " "
    .. LOVE_RUNNER
    .. " romdump/ --prepare-cache --dev --version heartgold --require bootstrap"
  return run(command)
end

-- The flushed snapshot in the private root: its binary index is stored
-- uncompressed, so the generation identity is readable from the raw
-- archive bytes, and the entry census is the ZIP member count minus the
-- index and results members.
local function flushedSnapshot(dataHome)
  local path = dataHome .. "/love/portemon/heartgold/cache.zip"
  local file = assert(io.open(path, "rb"), "the targeted prepare flushed no snapshot at " .. path)
  local bytes = file:read("*a")
  file:close()
  local generationId = bytes:match("(g:[0-9a-f]+)")
  Assert.notNil(generationId, "the flushed snapshot carries its native generation identity")
  local eocdStart = assert(bytes:match(".*()PK\005\006"), "the flushed snapshot carries a ZIP end record")
  local members = bytes:byte(eocdStart + 10) + bytes:byte(eocdStart + 11) * 256
  return generationId, members - 2
end

local function assertSourceLessFailure(output, exitStatus)
  Assert.isTrue(exitStatus ~= 0, "targeted work with no source must not claim readiness: " .. output)
  Assert.isTrue(
    output:find("CACHE_PREPARATION_FAILED", 1, true) ~= nil,
    "the failure is attributed to preparation, not the runner: " .. output
  )
  Assert.isTrue(
    output:lower():find("source", 1, true) ~= nil,
    "the causal failure names the missing source: " .. output
  )
end

function T.targeted_prepare_without_a_source_fails_causally_and_still_flushes_durably()
  local dataHome = privateRoot()
  local ok, err = pcall(function()
    local output, exitStatus = prepareBootstrap(dataHome)
    assertSourceLessFailure(output, exitStatus)
    -- Durability is part of a prepare attempt: the flush inside the real
    -- builder persisted a snapshot even though no work could run.
    local generationId, entries = flushedSnapshot(dataHome)
    Assert.isTrue(
      generationId:match("^g:[0-9a-f]+$") ~= nil,
      "the flushed snapshot publishes the native generation identity"
    )
    Assert.equal(entries, 0, "no work committed without a source")
  end)
  os.execute("rm -rf -- " .. shellQuote(dataHome))
  if not ok then
    error(err, 0)
  end
end

function T.warm_repeat_prepare_compiles_nothing_and_keeps_the_generation()
  local dataHome = privateRoot()
  local ok, err = pcall(function()
    local firstOutput, firstExit = prepareBootstrap(dataHome)
    assertSourceLessFailure(firstOutput, firstExit)
    local generationId = flushedSnapshot(dataHome)

    local output, exitStatus = prepareBootstrap(dataHome)
    assertSourceLessFailure(output, exitStatus)
    local repeatedGenerationId, entries = flushedSnapshot(dataHome)
    Assert.equal(repeatedGenerationId, generationId, "the warm repeat keeps the same generation identity")
    Assert.equal(entries, 0, "the warm repeat compiled no new work")
  end)
  os.execute("rm -rf -- " .. shellQuote(dataHome))
  if not ok then
    error(err, 0)
  end
end

-- A source-less complete prepare lists every failed job with its own
-- cause in one run instead of stopping at the first failure: both
-- discovery inventory and the mon catalog fail on the missing source and
-- both are named; the mon layout that depends on the catalog is not.
function T.complete_prepare_lists_every_failed_job_with_its_cause()
  local dataHome = privateRoot()
  local ok, err = pcall(function()
    local command = "env XDG_DATA_HOME="
      .. shellQuote(dataHome)
      .. " "
      .. LOVE_RUNNER
      .. " romdump/ --prepare-cache --dev --version heartgold --require complete --keep-going"
    local output, exitStatus = run(command)
    Assert.isTrue(exitStatus ~= 0, "a source-less complete prepare must not claim readiness: " .. output)
    Assert.isTrue(
      output:find("source-plan", 1, true) ~= nil,
      "the failure report names the source-plan job: " .. output
    )
    Assert.isTrue(
      output:find("mon-catalog", 1, true) ~= nil,
      "the failure report names the mon-catalog job in the same run: " .. output
    )
  end)
  os.execute("rm -rf -- " .. shellQuote(dataHome))
  if not ok then
    error(err, 0)
  end
end

return { tests = T }
